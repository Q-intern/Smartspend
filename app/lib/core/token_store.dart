import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class PendingPinState {
  final String ticket;
  final String mode; // 'verify' | 'setup'
  final Map<String, dynamic> user;
  final DateTime expiresAt;

  const PendingPinState({
    required this.ticket,
    required this.mode,
    required this.user,
    required this.expiresAt,
  });

  bool get isExpired => !expiresAt.isAfter(DateTime.now());
  Duration get remaining => expiresAt.difference(DateTime.now());
}

/// Token và trạng thái phiên lưu trong Keychain (iOS) / Keystore (Android).
/// Tuyệt đối không lưu cờ đã qua PIN ở SharedPreferences/localStorage thuần (B2).
class TokenStore {
  static const storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static const _refreshKey = 'refresh_token';
  static const _userIdKey = 'active_user_id';
  static const _pinVerifiedKey = 'session_pin_verified';

  static const _pendingTicketKey = 'pending_pin_ticket';
  static const _pendingModeKey = 'pending_pin_mode';
  static const _pendingUserKey = 'pending_pin_user';
  static const _pendingExpiresKey = 'pending_pin_expires_ms';

  String? accessToken;

  static String _hashToken(String rt) => sha256.convert(utf8.encode('pin_ok:$rt')).toString();

  Future<String?> readRefresh() => storage.read(key: _refreshKey);

  Future<String?> readUserId() => storage.read(key: _userIdKey);

  Future<void> saveUserId(String userId) => storage.write(key: _userIdKey, value: userId);

  /// Kiểm tra phiên hiện tại có cờ "đã qua bước PIN" khớp với refresh_token hay không.
  Future<bool> hasVerifiedPinForSession() async {
    final rt = await storage.read(key: _refreshKey);
    final flag = await storage.read(key: _pinVerifiedKey);
    if (rt == null || rt.isEmpty || flag == null || flag.isEmpty) return false;
    return flag == _hashToken(rt);
  }

  /// Xóa riêng cờ đã qua PIN (dùng khi cần buộc xác thực lại PIN hoặc kiểm thử B7).
  Future<void> clearPinVerifiedFlag() => storage.delete(key: _pinVerifiedKey);

  /// Ghi phiên ĐÃ HOÀN TẤT bước PIN (đăng ký tạo PIN xong, nhập đúng PIN đăng nhập, hoặc đặt lại PIN xong).
  Future<void> saveVerifiedSession(String access, String refresh, {String? userId}) async {
    accessToken = access;
    await clearPendingPin();
    await storage.write(key: _refreshKey, value: refresh);
    await storage.write(key: _pinVerifiedKey, value: _hashToken(refresh));
    final resolvedUser = userId ?? extractJwtUserId(access);
    if (resolvedUser != null && resolvedUser.isNotEmpty) {
      await storage.write(key: _userIdKey, value: resolvedUser);
    }
  }

  /// Xoay vòng cặp token khi phiên đã sẵn sàng: chỉ cập nhật cờ PIN nếu phiên trước đó đã được xác thực PIN.
  Future<void> save(String access, String refresh, {String? userId}) async {
    final wasVerified = await hasVerifiedPinForSession();
    accessToken = access;
    await storage.write(key: _refreshKey, value: refresh);
    if (wasVerified) {
      await storage.write(key: _pinVerifiedKey, value: _hashToken(refresh));
    }
    final resolvedUser = userId ?? extractJwtUserId(access);
    if (resolvedUser != null && resolvedUser.isNotEmpty) {
      await storage.write(key: _userIdKey, value: resolvedUser);
    }
  }

  /// Lưu trạng thái chờ PIN sau bước mật khẩu (tối đa 5 phút theo B2).
  /// Xóa mọi access/refresh token cũ để không có phiên dữ liệu nào tồn tại trước khi qua PIN.
  Future<void> savePendingPin({
    required String ticket,
    required String mode,
    required Map<String, dynamic> user,
    Duration ttl = const Duration(minutes: 5),
  }) async {
    accessToken = null;
    await storage.delete(key: _refreshKey);
    await storage.delete(key: _pinVerifiedKey);
    final expMs = DateTime.now().add(ttl).millisecondsSinceEpoch;
    await storage.write(key: _pendingTicketKey, value: ticket);
    await storage.write(key: _pendingModeKey, value: mode);
    await storage.write(key: _pendingUserKey, value: jsonEncode(user));
    await storage.write(key: _pendingExpiresKey, value: '$expMs');
    final uid = user['id'];
    if (uid is String && uid.isNotEmpty) {
      await storage.write(key: _userIdKey, value: uid);
    }
  }

  Future<PendingPinState?> readPendingPin() async {
    final ticket = await storage.read(key: _pendingTicketKey);
    final mode = await storage.read(key: _pendingModeKey);
    final userRaw = await storage.read(key: _pendingUserKey);
    final expRaw = await storage.read(key: _pendingExpiresKey);
    if (ticket == null || mode == null || expRaw == null) return null;
    final expMs = int.tryParse(expRaw);
    if (expMs == null) {
      await clearPendingPin();
      return null;
    }
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(expMs);
    Map<String, dynamic> user = {};
    if (userRaw != null && userRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(userRaw);
        if (decoded is Map) user = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    final state = PendingPinState(ticket: ticket, mode: mode, user: user, expiresAt: expiresAt);
    if (state.isExpired) {
      await clearPendingPin();
      return null;
    }
    return state;
  }

  Future<void> clearPendingPin() async {
    await storage.delete(key: _pendingTicketKey);
    await storage.delete(key: _pendingModeKey);
    await storage.delete(key: _pendingUserKey);
    await storage.delete(key: _pendingExpiresKey);
  }

  Future<void> clear() async {
    accessToken = null;
    await storage.delete(key: _refreshKey);
    await storage.delete(key: _userIdKey);
    await storage.delete(key: _pinVerifiedKey);
    await clearPendingPin();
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
