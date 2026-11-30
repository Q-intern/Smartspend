import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Token và mã người dùng đang đăng nhập lưu trong Keychain (iOS) / Keystore (Android).
/// Access token chỉ giữ trong bộ nhớ.
class TokenStore {
  static const storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static const _refreshKey = 'refresh_token';
  static const _userIdKey = 'active_user_id';

  String? accessToken;

  Future<String?> readRefresh() => storage.read(key: _refreshKey);

  Future<String?> readUserId() => storage.read(key: _userIdKey);

  Future<void> saveUserId(String userId) => storage.write(key: _userIdKey, value: userId);

  Future<void> save(String access, String refresh, {String? userId}) async {
    accessToken = access;
    await storage.write(key: _refreshKey, value: refresh);
    final resolvedUser = userId ?? extractJwtUserId(access);
    if (resolvedUser != null && resolvedUser.isNotEmpty) {
      await storage.write(key: _userIdKey, value: resolvedUser);
    }
  }

  Future<void> clear() async {
    accessToken = null;
    await storage.delete(key: _refreshKey);
    await storage.delete(key: _userIdKey);
  }
}

/// Giải mã payload của JWT để lấy trường `sub` (ID tài khoản) phục vụ gắn không gian khóa PIN.
String? extractJwtUserId(String? jwt) {
  if (jwt == null || jwt.isEmpty) return null;
  final parts = jwt.split('.');
  if (parts.length != 3) return null;
  try {
    final normalized = base64Url.normalize(parts[1]);
    final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
    if (payload is Map && payload['sub'] is String) {
      return payload['sub'] as String;
    }
  } catch (_) {}
  return null;
}
