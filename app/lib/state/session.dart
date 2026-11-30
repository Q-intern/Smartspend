import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/push.dart';
import '../core/secure_cache.dart';
import '../core/token_store.dart';
import '../core/vault.dart';

enum SessionStatus { loading, loggedOut, setupLock, locked, ready }

/// Trạng thái đăng nhập và khóa ứng dụng (UC01, UC02, UC03 & Mục 9).
class Session extends ChangeNotifier with WidgetsBindingObserver {
  final TokenStore tokens;
  final ApiClient api;
  final Vault vault;
  final SecureCache cache;
  final PushService push;

  Session({required this.tokens, required this.api, required this.vault, required this.cache, required this.push}) {
    api.onSessionExpired = () => logout(message: 'Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại.');
    WidgetsBinding.instance.addObserver(this);
  }

  SessionStatus status = SessionStatus.loading;
  String? message;
  bool obscured = false;
  bool rootedWarning = false;
  Map<String, dynamic>? pendingLink;
  DateTime? _backgroundAt;
  bool _loggingOut = false;

  void openLink(Map<String, dynamic> data) {
    pendingLink = data;
    notifyListeners();
  }

  void _set(SessionStatus s) {
    if (status == s) return;
    status = s;
    notifyListeners();
  }

  Future<void> init() async {
    rootedWarning = await _looksRooted();
    final rt = await tokens.readRefresh();
    if (rt == null) {
      vault.lock();
      return _set(SessionStatus.loggedOut);
    }

    var uid = await tokens.readUserId();
    if (uid == null || uid.isEmpty) {
      final refreshed = await api.refresh();
      if (!refreshed && api.refreshRejected) {
        return logout(message: 'Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại.');
      }
      uid = extractJwtUserId(tokens.accessToken);
      if (uid != null && uid.isNotEmpty) {
        await tokens.saveUserId(uid);
      }
    }

    if (uid != null && uid.isNotEmpty) {
      await vault.bindUser(uid);
    } else {
      vault.useLegacyFallback();
    }

    if (await vault.hasLockDisabled()) {
      await vault.unlockWithoutLock();
      return _enterReady();
    }
    _set(await vault.hasPin() ? SessionStatus.locked : SessionStatus.setupLock);
  }

  Future<void> login(String identifier, String password) async {
    final cleanId = identifier.trim();
    final r = await api.post('/auth/login', {
      'identifier': cleanId,
      'email': cleanId,
      'password': password,
      'device_name': _device(),
    });
    await _afterAuth(r);
  }

  Future<void> register(
    String name,
    String email,
    String phone,
    String password, {
    required bool termsAccepted,
    String termsVersion = '2026-11-30',
  }) async {
    final r = await api.post('/auth/register', {
      'full_name': name.trim(),
      'email': email.trim().toLowerCase(),
      'phone': phone.trim(),
      'password': password,
      'terms_accepted': termsAccepted,
      'terms_version': termsVersion,
      'device_name': _device(),
    });
    await _afterAuth(r);
  }

  /// Sau khi xác thực bằng mật khẩu (đăng nhập hoặc đăng ký):
  /// - Gắn kho PIN đúng theo ID tài khoản.
  /// - Tài khoản ĐÃ có PIN (hoặc đã tắt khóa) trên thiết bị này: vào thẳng app, KHÔNG bắt tạo/nhập lại PIN.
  /// - Tài khoản CHƯA có PIN trên thiết bị này: chuyển sang luồng tạo PIN đúng 1 lần.
  Future<void> _afterAuth(dynamic r) async {
    final access = r['access_token'] as String;
    final refresh = r['refresh_token'] as String;
    final userMap = r['user'];
    final userId = (userMap is Map ? userMap['id'] as String? : null) ?? extractJwtUserId(access);

    await tokens.save(access, refresh, userId: userId);
    message = null;

    if (userId != null && userId.isNotEmpty) {
      await vault.bindUser(userId);
    }
    await vault.resetFailedAttempts();

    if (await vault.hasLockDisabled()) {
      await vault.unlockWithoutLock();
      await _enterReady();
      return;
    }
    if (await vault.hasPin()) {
      await vault.unlockAfterPasswordAuth();
      await _enterReady();
      return;
    }
    _set(SessionStatus.setupLock);
  }

  Future<void> completeLockSetup(String pin, {required bool biometric}) async {
    await vault.setPin(pin);
    if (biometric) await vault.setBiometric(true);
    await _enterReady();
  }

  /// Trả về null nếu đúng, ngược lại số lần thử còn lại. Hết lượt thì xóa PIN tài khoản đó và buộc đăng nhập lại.
  Future<int?> unlockWithPin(String pin) async {
    if (await vault.unlockWithPin(pin)) {
      await _enterReady();
      return null;
    }
    final left = AppConfig.maxPinAttempts - await vault.failedAttempts();
    if (left <= 0) {
      await logout(
        resetPin: true,
        message: 'Bạn đã nhập sai PIN 5 lần. Vui lòng đăng nhập lại bằng mật khẩu để đặt PIN mới.',
      );
      return 0;
    }
    return left;
  }

  Future<bool> unlockWithBiometric() async {
    if (await vault.unlockWithBiometric()) {
      await _enterReady();
      return true;
    }
    return false;
  }

  Future<void> _enterReady() async {
    obscured = false;
    if (tokens.accessToken == null) {
      final ok = await api.refresh();
      if (!ok && api.refreshRejected) {
        return logout(message: 'Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại.');
      }
      final uid = extractJwtUserId(tokens.accessToken);
      if (uid != null && uid.isNotEmpty) {
        await tokens.saveUserId(uid);
        await vault.bindUser(uid);
      }
    }
    _set(SessionStatus.ready);
    push.register();
  }

  Future<bool> lockNow() async {
    if (status != SessionStatus.ready) return false;
    try {
      if (!await vault.hasPin() || status != SessionStatus.ready) return false;
    } catch (_) {
      return false;
    }
    vault.lock();
    _set(SessionStatus.locked);
    return true;
  }

  void _setObscured(bool v) {
    if (obscured == v) return;
    obscured = v;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        if (!Vault.authenticating && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) _setObscured(true);
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _backgroundAt ??= DateTime.now();
        if (!Vault.authenticating) _setObscured(true);
      case AppLifecycleState.resumed:
        final since = _backgroundAt;
        _backgroundAt = null;
        if (since != null && DateTime.now().difference(since) > AppConfig.lockAfter) {
          _setObscured(true);
          lockNow().whenComplete(() => _setObscured(false));
        } else {
          _setObscured(false);
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Đăng xuất: hủy refresh token ở server, xóa token và bộ nhớ đệm cục bộ.
  /// Mặc định GIỮ NGUYÊN mã PIN đã gắn với ID tài khoản để lần đăng nhập sau không phải tạo lại;
  /// chỉ xóa PIN của tài khoản hiện tại khi [resetPin] = true (quên PIN hoặc sai quá 5 lần).
  Future<void> logout({String? message, bool resetPin = false}) async {
    if (_loggingOut) return;
    _loggingOut = true;
    try {
      final rt = await tokens.readRefresh();
      if (rt != null) {
        try {
          await api.post('/auth/logout', {'refresh_token': rt, if (push.token != null) 'push_token': push.token});
        } catch (_) {}
      }
      await push.unregister();
      await tokens.clear();
      await cache.wipe();
      if (resetPin) {
        await vault.wipe();
      } else {
        vault.lock();
      }
      this.message = message;
      pendingLink = null;
      status = SessionStatus.loggedOut;
      notifyListeners();
    } finally {
      _loggingOut = false;
    }
  }

  String _device() => kIsWeb ? 'Web' : (defaultTargetPlatform == TargetPlatform.iOS ? 'iPhone' : 'Android');

  static Future<bool> _looksRooted() async {
    if (kIsWeb) return false;
    const paths = [
      '/system/app/Superuser.apk', '/sbin/su', '/system/bin/su', '/system/xbin/su', '/data/local/xbin/su',
      '/data/local/bin/su', '/system/sd/xbin/su', '/su/bin/su', '/data/adb/magisk',
      '/Applications/Cydia.app', '/Library/MobileSubstrate/MobileSubstrate.dylib', '/bin/bash', '/usr/sbin/sshd',
      '/etc/apt', '/private/var/lib/apt/',
    ];
    final checks = defaultTargetPlatform == TargetPlatform.iOS ? paths.sublist(9) : paths.sublist(0, 9);
    for (final p in checks) {
      try {
        if (await File(p).exists()) return true;
      } catch (_) {}
    }
    return false;
  }
}
