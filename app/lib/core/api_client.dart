import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'config.dart';
import 'token_store.dart';

/// Lỗi trả về từ server, mang thông báo tiếng Việt để hiển thị.
class ApiException implements Exception {
  final int status;
  final String code;
  final String message;
  final Map<String, dynamic>? details;
  ApiException(this.status, this.code, this.message, [this.details]);
  @override
  String toString() => message;
}

/// Gọi API qua HTTPS (bản phát hành). Tự đính kèm access token và tự xin token mới khi hết hạn.
class ApiClient {
  final TokenStore tokens;
  final Dio dio;
  void Function()? onSessionExpired;
  Future<bool>? _refreshing;

  ApiClient(this.tokens)
      : dio = Dio(BaseOptions(
          baseUrl: AppConfig.apiUrl,
          // Server miễn phí trên cloud có thể mất vài chục giây để "thức dậy" sau thời gian không dùng.
          connectTimeout: const Duration(seconds: 25),
          receiveTimeout: const Duration(seconds: 60),
          contentType: 'application/json',
        )) {
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (o, h) {
        final t = tokens.accessToken;
        if (t != null && o.extra['noAuth'] != true) o.headers['authorization'] = 'Bearer $t';
        h.next(o);
      },
      onError: (e, h) async {
        final res = e.response;
        final isAuthPath = e.requestOptions.path.startsWith('/auth/');
        if (res?.statusCode == 401 && !isAuthPath && e.requestOptions.extra['retried'] != true) {
          if (await refresh()) {
            final o = e.requestOptions..extra['retried'] = true;
            o.headers['authorization'] = 'Bearer ${tokens.accessToken}';
            try {
              return h.resolve(await dio.fetch(o));
            } on DioException catch (e2) {
              return h.next(e2);
            }
          }
          if (!refreshRejected) {
            // Không làm mới được vì mất mạng hoặc server lỗi tạm thời: giữ phiên (không đăng xuất),
            // báo lỗi kết nối để người dùng thử lại.
            return h.next(DioException(requestOptions: e.requestOptions, type: DioExceptionType.connectionError, error: e.error));
          }
          // Server từ chối refresh token (hết hạn, bị thu hồi): kết thúc phiên (UC02 - 6a1).
          onSessionExpired?.call();
        }
        h.next(e);
      },
    ));
  }

  /// Lần làm mới gần nhất bị từ chối hẳn: server trả 401 (refresh token hết hạn, không hợp lệ, bị thu hồi)
  /// hoặc máy không còn refresh token. Mất mạng hay server lỗi tạm thời thì là false: phiên vẫn còn.
  bool refreshRejected = false;

  Future<void>? _resolvingDebugUrl;

  /// Ở chế độ debug khi chưa truyền `--dart-define=API_URL=...`, tự dò nhanh server đang chạy
  /// trên máy tính (`10.0.2.2:8080` cho máy ảo Android, `127.0.0.1:8080` cho `adb reverse`/desktop)
  /// để tránh kẹt timeout vào server cloud.
  Future<void> _ensureDebugBaseUrl() async {
    if (!kDebugMode || AppConfig.hasExplicitApiUrl || dio.options.baseUrl != AppConfig.cloudApiUrl) {
      return;
    }
    await (_resolvingDebugUrl ??= () async {
      final candidates = [
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) 'http://10.0.2.2:8080/api/v1',
        'http://127.0.0.1:8080/api/v1',
      ];
      final probe = Dio(BaseOptions(
        connectTimeout: const Duration(milliseconds: 900),
        receiveTimeout: const Duration(milliseconds: 900),
      ));
      try {
        final results = await Future.wait(candidates.map((base) async {
          try {
            final res = await probe.get('$base/health');
            return res.statusCode == 200 ? base : null;
          } catch (_) {
            return null;
          }
        }));
        final found = results.whereType<String>().firstOrNull;
        if (found != null) {
          dio.options.baseUrl = found;
          AppConfig.setDebugResolvedUrl(found);
        }
      } finally {
        probe.close(force: true);
        _resolvingDebugUrl = null;
      }
    }());
  }

  /// Xin cặp token mới bằng refresh token. Gộp các lần gọi đồng thời thành một
  /// (refresh token xoay vòng: gửi trùng sẽ bị server coi là token bị đánh cắp).
  Future<bool> refresh() {
    return _refreshing ??= () async {
      try {
        await _ensureDebugBaseUrl();
        final rt = await tokens.readRefresh();
        if (rt == null) {
          refreshRejected = true;
          return false;
        }
        final r = await dio.post('/auth/refresh',
            data: {'refresh_token': rt}, options: Options(extra: {'noAuth': true}));
        await tokens.save(r.data['access_token'] as String, r.data['refresh_token'] as String);
        refreshRejected = false;
        return true;
      } on DioException catch (e) {
        refreshRejected = e.response?.statusCode == 401;
        return false;
      } catch (_) {
        refreshRejected = false;
        return false;
      } finally {
        Future.microtask(() => _refreshing = null);
      }
    }();
  }

  Future<dynamic> _wrap(Future<Response> Function() fn) async {
    try {
      await _ensureDebugBaseUrl();
      final r = await fn();
      return r.data;
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map && data['error'] is Map) {
        final err = data['error'] as Map;
        throw ApiException(e.response!.statusCode ?? 0, '${err['code']}', '${err['message']}',
            err['details'] is Map ? Map<String, dynamic>.from(err['details'] as Map) : null);
      }
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        final msg = kDebugMode
            ? 'Không kết nối được máy chủ (${dio.options.baseUrl}). Kiểm tra server đang chạy và cấu hình API_URL.'
            : 'Không kết nối được máy chủ. Kiểm tra mạng và thử lại.';
        throw ApiException(0, 'offline', msg);
      }
      throw ApiException(e.response?.statusCode ?? 0, 'error', 'Có lỗi xảy ra, vui lòng thử lại.');
    }
  }

  /// GET tự thử lại 1 lần khi lỗi mạng (an toàn vì GET không thay đổi dữ liệu).
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    final q = query?..removeWhere((k, v) => v == null || v == '');
    try {
      return await _wrap(() => dio.get(path, queryParameters: q));
    } on ApiException catch (e) {
      if (e.code != 'offline') rethrow;
      await Future.delayed(const Duration(seconds: 2));
      return _wrap(() => dio.get(path, queryParameters: q));
    }
  }
  Future<dynamic> post(String path, [Object? body]) => _wrap(() => dio.post(path, data: body ?? {}));
  Future<dynamic> postWithBearer(String path, Object? body, String? bearerToken) => _wrap(
        () => dio.post(
          path,
          data: body ?? {},
          options: Options(
            extra: {'noAuth': true},
            headers: {
              if (bearerToken != null && bearerToken.isNotEmpty) 'authorization': 'Bearer $bearerToken',
            },
          ),
        ),
      );
  Future<dynamic> patch(String path, Object body) => _wrap(() => dio.patch(path, data: body));
  Future<dynamic> delete(String path, {Object? body, Map<String, dynamic>? query}) =>
      _wrap(() => dio.delete(path, data: body, queryParameters: query));

  Future<dynamic> uploadBytes(String path, Uint8List bytes) => _wrap(() => dio.post(path,
      data: Stream.fromIterable([bytes]),
      options: Options(contentType: 'application/octet-stream', headers: {'content-length': bytes.length})));

  Future<Uint8List> getBytes(String path) async {
    final r = await _wrap(() => dio.get<List<int>>(path, options: Options(responseType: ResponseType.bytes)));
    return Uint8List.fromList(r as List<int>);
  }
}
