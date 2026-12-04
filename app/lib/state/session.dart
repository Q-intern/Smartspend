import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/push.dart';
import '../core/secure_cache.dart';
import '../core/token_store.dart';
import '../core/vault.dart';

/// Các trạng thái phiên tại cổng điều hướng gốc (_Gate):
/// - [loggedOut]: Đã đăng xuất.
/// - [awaitingPin]: Đã đúng mật khẩu (hoặc vừa đăng ký) nhưng CHƯA qua bước mã PIN — cấm tải/hiển thị dữ liệu.
/// - [consentGate]: Đã qua bước mã PIN nhưng tài khoản chưa có bản ghi đồng ý hoặc phiên bản thấp hơn MIN_CONSENT_VERSION (A4-e).
/// - [locked]: Phiên đã sẵn sàng trước đó nhưng đang khóa màn hình tạm thời khi mở lại app / quay lại từ nền.
/// - [ready]: Sẵn sàng — trạng thái DUY NHẤT được vào ứng dụng và tải dữ liệu người dùng.
enum SessionStatus { loading, loggedOut, awaitingPin, consentGate, locked, ready }

/// Chế độ con của trạng thái [SessionStatus.awaitingPin]:
/// - [verify]: Tài khoản đã có PIN trên máy chủ -> nhập PIN 1 lần (không xác nhận lại, không sinh trắc học).
/// - [syncLocal]: Tài khoản cũ mới chỉ có PIN cục bộ trên máy -> nhập PIN 1 lần, đúng thì đồng bộ âm thầm lên máy chủ (B3).
/// - [setup]: Tài khoản mới đăng ký hoặc tài khoản cũ chưa từng có PIN -> tạo PIN (nhập + xác nhận 1 lần).
enum PinPendingMode { verify, syncLocal, setup }

class PinCheckOutcome {
  final bool ok;
  final String? message;
  final int? remainingBeforeLock;
  final int? remainingUntilReset;
  final int lockedSeconds;
  final bool resetRequired;
  final bool sessionExpired;

  const PinCheckOutcome({
    required this.ok,
    this.message,
    this.remainingBeforeLock,
    this.remainingUntilReset,
    this.lockedSeconds = 0,
    this.resetRequired = false,
    this.sessionExpired = false,
  });
}

/// Quản lý phiên đăng nhập, bước mã PIN bắt buộc (Phần B) và cổng đồng ý điều khoản (Phần A).
class Session extends ChangeNotifier with WidgetsBindingObserver {
  final TokenStore tokens;
  final ApiClient api;
  final Vault vault;
  final SecureCache cache;
  final PushService push;
  bool enforceConsentGate;
  String minConsentVersion;

  Session({
    required this.tokens,
    required this.api,
    required this.vault,
    required this.cache,
    required this.push,
    this.enforceConsentGate = true,
    this.minConsentVersion = '2026-11-30',
  }) {
    api.onSessionExpired = () => logout(message: 'Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại.');
    WidgetsBinding.instance.addObserver(this);
  }

  static const pendingPinTimeout = Duration(minutes: 5);

  SessionStatus status = SessionStatus.loading;
  PinPendingMode pendingMode = PinPendingMode.verify;
  String? _pendingTicket;
  DateTime? pendingExpiresAt;
  Map<String, dynamic>? currentUser;

  int pinLockedSeconds = 0;
  bool pinResetRequired = false;
  int? remainingUntilReset;

  String? message;
  bool obscured = false;
  bool rootedWarning = false;
  Map<String, dynamic>? pendingLink;
  DateTime? _backgroundAt;
  DateTime? _justUnlockedAt;
  bool _loggingOut = false;
  bool _forcePinOnLocked = false;

  String? get pendingTicket => _pendingTicket;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Lưu liên kết từ thông báo đẩy / deep link; chỉ được thực thi sau khi trạng thái đạt [SessionStatus.ready] (B2).
  void openLink(Map<String, dynamic> data) {
    pendingLink = data;
    if (status == SessionStatus.ready) {
      notifyListeners();
    }
  }

  void _set(SessionStatus s) {
    if (status == s) return;
    status = s;
    notifyListeners();
  }

  bool needsConsentForUser(Map<String, dynamic>? u) {
    if (!enforceConsentGate || u == null) return false;
    final ver = (u['terms_version'] as String?)?.trim() ?? '';
    final acceptedAt = u['terms_accepted_at'];
    final ageAt = u['age_verified_at'];
    if (ver.isEmpty || acceptedAt == null || ageAt == null) return true;
    return ver.compareTo(minConsentVersion) < 0;
  }

  Future<void> init() async {
    rootedWarning = await _looksRooted();
    final rt = await tokens.readRefresh();

    // 1. Không có refresh_token: kiểm tra xem có đang dở bước chờ PIN (còn trong hạn 5 phút) không.
    if (rt == null) {
      final pending = await tokens.readPendingPin();
      if (pending != null) {
        await _restorePendingPin(pending);
        return;
      }
      vault.lock();
      return _set(SessionStatus.loggedOut);
    }

    // 2. Có refresh_token: kiểm tra cờ phiên đã xác thực PIN trong Keychain/Keystore (B2 & B7).
    final hasPinFlag = await tokens.hasVerifiedPinForSession();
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

    // Nếu cờ session_pin_verified bị xóa/sửa (B7): buộc hỏi lại mã PIN, không cho mở thẳng bằng _kPlain/sinh trắc học.
    if (!hasPinFlag) {
      _forcePinOnLocked = true;
      vault.lock();
      pinLockedSeconds = await vault.localLockRemainingSeconds();
      return _set(SessionStatus.locked);
    }

    _forcePinOnLocked = false;
    if (await vault.hasLockDisabled()) {
      await vault.unlockWithoutLock();
      return _enterReady();
    }
    pinLockedSeconds = await vault.localLockRemainingSeconds();
    _set(SessionStatus.locked);
  }

  Future<void> _restorePendingPin(PendingPinState p) async {
    _pendingTicket = p.ticket;
    pendingExpiresAt = p.expiresAt;
    currentUser = p.user;
    pinResetRequired = p.user['pin_reset_required'] == true;
    pinLockedSeconds = (p.user['pin_locked_seconds'] as num?)?.toInt() ?? 0;
    final uid = p.user['id'] as String?;
    if (uid != null && uid.isNotEmpty) {
      await vault.bindUser(uid);
    }
    if (p.mode == 'verify') {
      pendingMode = PinPendingMode.verify;
    } else {
      pendingMode = await vault.hasPin() ? PinPendingMode.syncLocal : PinPendingMode.setup;
    }
    _set(SessionStatus.awaitingPin);
  }

  Future<void> login(String identifier, String password) async {
    final cleanId = identifier.trim();
    final r = await api.post('/auth/login', {
      'identifier': cleanId,
      'email': cleanId,
      'password': password,
      'device_name': _device(),
    });
    await _enterPendingFromAuth(Map<String, dynamic>.from(r as Map));
  }

  Future<void> register(
    String name,
    String email,
    String phone,
    String password, {
    required bool termsAccepted,
    bool ageConfirmed = true,
    int minAge = 16,
    String termsVersion = '2026-11-30',
    String docSha256 = 'sha256_pending',
    String appVersion = '1.0.0+1',
    String locale = 'vi',
  }) async {
    final r = await api.post('/auth/register', {
      'full_name': name.trim(),
      'email': email.trim().toLowerCase(),
      'phone': phone.trim(),
      'password': password,
      'terms_accepted': termsAccepted,
      'age_confirmed': ageConfirmed,
      'min_age': minAge,
      'terms_version': termsVersion,
      'doc_sha256': docSha256,
      'app_version': appVersion,
      'locale': locale,
      'device_name': _device(),
    });
    await _enterPendingFromAuth(Map<String, dynamic>.from(r as Map));
  }

  Future<void> _enterPendingFromAuth(Map<String, dynamic> r) async {
    final user = r['user'] is Map ? Map<String, dynamic>.from(r['user'] as Map) : <String, dynamic>{};
    final ticket = (r['pin_ticket'] as String?) ?? '';
    final ttlSec = (r['pin_ticket_expires_in'] as num?)?.toInt() ?? pendingPinTimeout.inSeconds;
    final serverStatus = (r['pin_status'] as String?) ??
        (user['has_pin'] == true ? 'required' : 'setup_required');

    final uid = (user['id'] as String?) ?? extractJwtUserId(ticket);
    if (uid != null && uid.isNotEmpty) {
      await vault.bindUser(uid);
    }

    pinResetRequired = r['pin_reset_required'] == true;
    pinLockedSeconds = (r['pin_locked_seconds'] as num?)?.toInt() ?? 0;
    final failedCount = (r['pin_failed_count'] as num?)?.toInt() ?? 0;
    remainingUntilReset = failedCount > 0 ? (10 - failedCount).clamp(0, 10) : null;

    final rawMode = serverStatus == 'required' ? 'verify' : 'setup';
    if (rawMode == 'verify') {
      pendingMode = PinPendingMode.verify;
    } else {
      // B3: Tài khoản cũ mới chỉ có PIN cục bộ trên máy -> hiện màn nhập 1 lần để đồng bộ âm thầm lên máy chủ.
      pendingMode = await vault.hasPin() ? PinPendingMode.syncLocal : PinPendingMode.setup;
    }

    final ttl = Duration(seconds: ttlSec);
    _pendingTicket = ticket;
    pendingExpiresAt = DateTime.now().add(ttl);
    currentUser = {
      ...user,
      'pin_reset_required': pinResetRequired,
      'pin_locked_seconds': pinLockedSeconds,
    };
    message = null;

    await tokens.savePendingPin(
      ticket: ticket,
      mode: rawMode,
      user: currentUser!,
      ttl: ttl,
    );
    status = SessionStatus.awaitingPin;
    notifyListeners();
  }

  /// Kiểm tra và hủy phiên chờ PIN nếu đã quá 5 phút (B2).
  Future<bool> expirePendingIfNeeded() async {
    if (status != SessionStatus.awaitingPin) return false;
    final exp = pendingExpiresAt;
    if (exp != null && DateTime.now().isAfter(exp)) {
      await cancelPendingPin(message: 'Phiên chờ nhập mã PIN đã quá 5 phút. Vui lòng đăng nhập lại.');
      return true;
    }
    return false;
  }

  /// Nút Back hoặc "Đăng nhập tài khoản khác" trên màn chờ PIN: hủy phiên chờ, về màn đăng nhập (B2).
  Future<void> cancelPendingPin({String? message}) async {
    _pendingTicket = null;
    pendingExpiresAt = null;
    currentUser = null;
    pinLockedSeconds = 0;
    pinResetRequired = false;
    remainingUntilReset = null;
    await tokens.clear();
    vault.lock();
    this.message = message;
    status = SessionStatus.loggedOut;
    notifyListeners();
  }

  /// Hoàn tất thiết lập mã PIN lần đầu (sau đăng ký hoặc tài khoản cũ chưa từng có PIN).
  Future<void> completeLockSetup(String pin, {required bool biometric}) async {
    if (await expirePendingIfNeeded()) {
      throw ApiException(401, 'pin_session_expired', 'Phiên chờ tạo mã PIN đã hết hạn, vui lòng đăng nhập lại.');
    }
    final res = await api.postWithBearer('/auth/pin/setup', {'pin': pin}, _pendingTicket);
    await _finalizePinVerifiedSession(Map<String, dynamic>.from(res as Map), pin: pin, enableBiometric: biometric);
  }

  /// Xác thực mã PIN ở bước 2 đăng nhập ([SessionStatus.awaitingPin]).
  Future<PinCheckOutcome> submitLoginPin(String pin) async {
    if (await expirePendingIfNeeded()) {
      return const PinCheckOutcome(
        ok: false,
        sessionExpired: true,
        message: 'Phiên chờ nhập mã PIN đã quá 5 phút. Vui lòng đăng nhập lại.',
      );
    }
    if (pinResetRequired) {
      return const PinCheckOutcome(
        ok: false,
        resetRequired: true,
        remainingUntilReset: 0,
        message: 'Bạn đã nhập sai mã PIN 10 lần. Vui lòng chọn "Quên mã PIN?" để xác minh email.',
      );
    }

    // B3: Đồng bộ một lần, âm thầm từ PIN cục bộ lên máy chủ cho tài khoản cũ.
    if (pendingMode == PinPendingMode.syncLocal) {
      final localLock = await vault.localLockRemainingSeconds();
      if (localLock > 0) {
        pinLockedSeconds = localLock;
        notifyListeners();
        return PinCheckOutcome(
          ok: false,
          lockedSeconds: localLock,
          message: 'Nhập sai quá nhiều lần. Vui lòng chờ $localLock giây rồi thử lại.',
        );
      }
      final okLocal = await vault.unlockWithPin(pin);
      if (!okLocal) {
        final fails = await vault.failedAttempts();
        if (fails >= 10) {
          pinResetRequired = true;
          notifyListeners();
          return const PinCheckOutcome(
            ok: false,
            resetRequired: true,
            remainingUntilReset: 0,
            message: 'Bạn đã nhập sai mã PIN 10 lần. Vui lòng chọn "Quên mã PIN?" để xác minh email.',
          );
        }
        final lockSec = await vault.localLockRemainingSeconds();
        if (lockSec > 0) {
          pinLockedSeconds = lockSec;
          notifyListeners();
          return PinCheckOutcome(
            ok: false,
            lockedSeconds: lockSec,
            remainingUntilReset: 10 - fails,
            message: 'Tạm khóa nhập PIN trong $lockSec giây.',
          );
        }
        final rem = (5 - fails).clamp(0, 5);
        return PinCheckOutcome(
          ok: false,
          remainingBeforeLock: rem,
          remainingUntilReset: 10 - fails,
          message: 'Mã PIN không đúng. Còn $rem lần thử trước khi tạm khóa.',
        );
      }

      try {
        final res = await api.postWithBearer(
          '/auth/pin/setup',
          {'pin': pin, 'sync_local': true},
          _pendingTicket,
        );
        await _finalizePinVerifiedSession(Map<String, dynamic>.from(res as Map), pin: pin);
        return const PinCheckOutcome(ok: true);
      } on ApiException catch (e) {
        if (e.code != 'pin_already_set') {
          if (e.code == 'pin_session_expired') {
            await cancelPendingPin(message: e.message);
            return PinCheckOutcome(ok: false, sessionExpired: true, message: e.message);
          }
          return PinCheckOutcome(ok: false, message: e.message);
        }
        pendingMode = PinPendingMode.verify;
      }
    }

    try {
      final res = await api.postWithBearer('/auth/pin/verify', {'pin': pin}, _pendingTicket);
      await _finalizePinVerifiedSession(Map<String, dynamic>.from(res as Map), pin: pin);
      return const PinCheckOutcome(ok: true);
    } on ApiException catch (e) {
      return _handleServerPinError(e, isLoginStep: true);
    }
  }

  /// Mở khóa màn hình khi phiên đã đăng nhập sẵn ([SessionStatus.locked]).
  /// Ưu tiên kiểm tra trên máy chủ để đồng bộ bộ đếm bền vững B4; khi mất mạng thì kiểm tra bằng kho cục bộ Vault.
  Future<PinCheckOutcome> unlockWithPin(String pin) async {
    try {
      if (tokens.accessToken == null) {
        await api.refresh();
      }
      if (tokens.accessToken != null) {
        await api.post('/auth/pin/verify', {'pin': pin});
        final uid = (await tokens.readUserId()) ?? extractJwtUserId(tokens.accessToken);
        if (uid != null && uid.isNotEmpty) {
          await vault.bindUser(uid);
        }
        await vault.setPin(pin);
        // Nếu trước đó cờ phiên bị mất (B7), khôi phục lại cờ sau khi đã xác thực đúng PIN.
        final rt = await tokens.readRefresh();
        if (rt != null && tokens.accessToken != null) {
          await tokens.saveVerifiedSession(tokens.accessToken!, rt, userId: uid);
        }
        _forcePinOnLocked = false;
        pinLockedSeconds = 0;
        pinResetRequired = false;
        _justUnlockedAt = DateTime.now();
        _backgroundAt = null;
        await _enterReady();
        return const PinCheckOutcome(ok: true);
      }
    } on ApiException catch (e) {
      if (e.code != 'offline') {
        return _handleServerPinError(e, isLoginStep: false);
      }
    }

    // Dự phòng ngoại tuyến khi phiên đã có trên máy: dùng kho PBKDF2 cục bộ kèm cùng lịch khóa lũy tiến B4.
    final localLock = await vault.localLockRemainingSeconds();
    if (localLock > 0) {
      pinLockedSeconds = localLock;
      notifyListeners();
      return PinCheckOutcome(
        ok: false,
        lockedSeconds: localLock,
        message: 'Tạm khóa nhập PIN. Vui lòng chờ $localLock giây.',
      );
    }
    if (await vault.unlockWithPin(pin)) {
      if (_forcePinOnLocked) {
        final rt = await tokens.readRefresh();
        if (rt != null && tokens.accessToken != null) {
          await tokens.saveVerifiedSession(tokens.accessToken!, rt);
        }
        _forcePinOnLocked = false;
      }
      _justUnlockedAt = DateTime.now();
      _backgroundAt = null;
      await _enterReady();
      return const PinCheckOutcome(ok: true);
    }
    final fails = await vault.failedAttempts();
    if (fails >= 10) {
      await logout(
        resetPin: false,
        message: 'Bạn đã nhập sai mã PIN 10 lần. Phiên đã bị hủy — vui lòng đăng nhập và dùng "Quên mã PIN?".',
      );
      return const PinCheckOutcome(
        ok: false,
        resetRequired: true,
        remainingUntilReset: 0,
        message: 'Đã nhập sai mã PIN 10 lần, phiên đăng nhập bị hủy.',
      );
    }
    final nextLock = await vault.localLockRemainingSeconds();
    if (nextLock > 0) {
      pinLockedSeconds = nextLock;
      notifyListeners();
      return PinCheckOutcome(
        ok: false,
        lockedSeconds: nextLock,
        remainingUntilReset: 10 - fails,
        message: 'Nhập sai quá nhiều lần. Vui lòng chờ $nextLock giây.',
      );
    }
    final rem = (5 - fails).clamp(0, 5);
    return PinCheckOutcome(
      ok: false,
      remainingBeforeLock: rem,
      remainingUntilReset: 10 - fails,
      message: 'Sai mã PIN. Còn $rem lần thử trước khi tạm khóa.',
    );
  }

  Future<PinCheckOutcome> _handleServerPinError(ApiException e, {required bool isLoginStep}) async {
    final d = e.details ?? const <String, dynamic>{};
    if (e.code == 'pin_session_expired') {
      if (isLoginStep) await cancelPendingPin(message: e.message);
      return PinCheckOutcome(ok: false, sessionExpired: true, message: e.message);
    }
    if (e.code == 'pin_reset_required') {
      pinResetRequired = true;
      pinLockedSeconds = 0;
      remainingUntilReset = 0;
      if (!isLoginStep) {
        // Đang ở màn khóa của phiên cũ mà sai đủ 10 lần -> thu hồi phiên dữ liệu ngay lập tức (B4).
        await tokens.clear();
        vault.lock();
        status = SessionStatus.awaitingPin;
        pendingMode = PinPendingMode.verify;
      }
      notifyListeners();
      return PinCheckOutcome(
        ok: false,
        resetRequired: true,
        remainingUntilReset: 0,
        message: e.message,
      );
    }
    if (e.code == 'pin_locked') {
      final sec = (d['retry_after_seconds'] as num?)?.toInt() ?? 30;
      final remReset = (d['remaining_until_reset'] as num?)?.toInt();
      pinLockedSeconds = sec;
      remainingUntilReset = remReset;
      notifyListeners();
      return PinCheckOutcome(
        ok: false,
        lockedSeconds: sec,
        remainingUntilReset: remReset,
        message: e.message,
      );
    }
    final remLock = (d['remaining_before_lock'] as num?)?.toInt();
    final remReset = (d['remaining_until_reset'] as num?)?.toInt();
    remainingUntilReset = remReset;
    notifyListeners();
    return PinCheckOutcome(
      ok: false,
      remainingBeforeLock: remLock,
      remainingUntilReset: remReset,
      message: e.message,
    );
  }

  /// Bước 1 Quên mã PIN (B5): yêu cầu gửi mã xác minh 6 số tới email đã đăng ký.
  Future<Map<String, dynamic>> requestForgotPinCode({String? identifier, String? password}) async {
    final bearer = status == SessionStatus.awaitingPin ? _pendingTicket : tokens.accessToken;
    final res = await api.postWithBearer(
      '/auth/pin/forgot/request',
      {
        if (identifier != null && identifier.isNotEmpty) 'identifier': identifier.trim(),
        if (password != null && password.isNotEmpty) 'password': password,
        'device_name': _device(),
      },
      bearer,
    );
    return Map<String, dynamic>.from(res as Map);
  }

  /// Bước 2 Quên mã PIN: xác minh mã OTP 6 số nhận qua email.
  Future<String> verifyForgotPinCode({required String forgotTicket, required String code}) async {
    final res = await api.postWithBearer('/auth/pin/forgot/verify', {'code': code.trim()}, forgotTicket);
    return (res as Map)['reset_token'] as String;
  }

  /// Bước 3 Quên mã PIN: lưu mã PIN mới sau khi đã xác minh email thành công.
  Future<void> confirmForgotPinReset({required String resetToken, required String newPin}) async {
    final res = await api.postWithBearer('/auth/pin/forgot/confirm', {'new_pin': newPin}, resetToken);
    await _finalizePinVerifiedSession(Map<String, dynamic>.from(res as Map), pin: newPin);
  }

  /// Đổi mã PIN chủ động trong Cài đặt (khi đã đăng nhập sẵn sàng).
  Future<void> changePin({required String currentPin, required String newPin}) async {
    await api.post('/auth/pin/change', {'current_pin': currentPin, 'new_pin': newPin});
    await vault.setPin(newPin);
  }

  /// Quên mật khẩu bước 1: gửi mã 6 số tới email đăng ký của tài khoản (nhập email hoặc số điện thoại).
  /// Trả về vé đặt lại mật khẩu (10 phút) và chế độ gửi của server ('email' hoặc 'simulated').
  /// Phản hồi giống nhau dù tài khoản có tồn tại hay không.
  Future<({String ticket, String delivery})> requestPasswordReset(String identifier) async {
    final res = await api.postWithBearer('/auth/password/forgot/request', {'identifier': identifier.trim()}, null);
    final m = res as Map;
    return (ticket: m['reset_ticket'] as String, delivery: (m['delivery'] as String?) ?? 'email');
  }

  /// Quên mật khẩu bước 2: mã xác minh + mật khẩu mới. Server hủy mọi phiên; người dùng đăng nhập lại.
  Future<void> confirmPasswordReset({
    required String resetTicket,
    required String code,
    required String newPassword,
  }) async {
    await api.postWithBearer(
      '/auth/password/forgot/confirm',
      {'code': code.trim(), 'new_password': newPassword},
      resetTicket,
    );
  }

  /// Đổi mật khẩu khi đang đăng nhập: giữ phiên trên máy này, phiên ở máy khác bị đăng xuất.
  /// Trả về số phiên khác đã bị hủy.
  Future<int> changePassword({required String currentPassword, required String newPassword}) async {
    final rt = await tokens.readRefresh();
    final res = await api.post('/auth/password/change', {
      'current_password': currentPassword,
      'new_password': newPassword,
      if (rt != null) 'refresh_token': rt,
    });
    return ((res as Map)['other_sessions_revoked'] as num?)?.toInt() ?? 0;
  }

  /// Đổi email bước 1: xác nhận mật khẩu, server gửi mã tới email mới.
  /// Trả về email mới đã che bớt và cách gửi ('email' hoặc 'simulated').
  Future<({String masked, String delivery})> requestEmailChange({required String newEmail, required String password}) async {
    final res = await api.post('/account/email/request', {'new_email': newEmail.trim(), 'password': password});
    final m = res as Map;
    return (masked: m['masked_email'] as String, delivery: (m['delivery'] as String?) ?? 'email');
  }

  /// Đổi email bước 2: nhập mã nhận ở email mới. Trả về hồ sơ đã cập nhật.
  Future<Map<String, dynamic>> confirmEmailChange(String code) async {
    final res = await api.post('/account/email/confirm', {'code': code.trim()});
    final me = Map<String, dynamic>.from(res as Map);
    currentUser = {...?currentUser, 'email': me['email']};
    return me;
  }

  /// Đổi số điện thoại (xác nhận bằng mật khẩu). Trả về hồ sơ đã cập nhật.
  Future<Map<String, dynamic>> changePhone({required String phone, required String password}) async {
    final res = await api.patch('/account/phone', {'phone': phone.trim(), 'password': password});
    final me = Map<String, dynamic>.from(res as Map);
    currentUser = {...?currentUser, 'phone': me['phone']};
    return me;
  }

  /// Tải bản sao toàn bộ dữ liệu của tài khoản (JSON, mã hóa UTF-8).
  Future<Uint8List> exportMyData() => api.getBytes('/account/export');

  /// Xóa tài khoản và toàn bộ dữ liệu trên máy chủ (cần mật khẩu), rồi xóa sạch dữ liệu trên máy này.
  Future<void> deleteAccount(String password) async {
    await api.post('/account/delete', {'password': password});
    // Tài khoản đã bị xóa trên máy chủ: dọn từng phần trên máy, một bước lỗi không được chặn việc đăng xuất.
    for (final step in <Future<void> Function()>[push.unregister, tokens.clear, cache.wipe, vault.wipe]) {
      try {
        await step();
      } catch (_) {}
    }
    _pendingTicket = null;
    pendingExpiresAt = null;
    currentUser = null;
    pinLockedSeconds = 0;
    pinResetRequired = false;
    remainingUntilReset = null;
    _forcePinOnLocked = false;
    message = 'Tài khoản và toàn bộ dữ liệu của bạn đã được xóa.';
    pendingLink = null;
    status = SessionStatus.loggedOut;
    notifyListeners();
  }

  /// Sinh trắc học CHỈ dùng để mở khóa khi phiên đã đăng nhập ([SessionStatus.locked]),
  /// TUYỆT ĐỐI KHÔNG dùng ở bước đăng nhập [SessionStatus.awaitingPin] (B6) hoặc khi mất cờ phiên.
  Future<bool> unlockWithBiometric() async {
    if (status != SessionStatus.locked || _forcePinOnLocked) return false;
    if (await vault.unlockWithBiometric()) {
      _justUnlockedAt = DateTime.now();
      _backgroundAt = null;
      await _enterReady();
      return true;
    }
    return false;
  }

  bool get canUseBiometricUnlock => status == SessionStatus.locked && !_forcePinOnLocked;

  Future<void> _finalizePinVerifiedSession(
    Map<String, dynamic> res, {
    required String pin,
    bool enableBiometric = false,
  }) async {
    final access = res['access_token'] as String;
    final refresh = res['refresh_token'] as String;
    final user = res['user'] is Map ? Map<String, dynamic>.from(res['user'] as Map) : <String, dynamic>{};
    final uid = (user['id'] as String?) ?? extractJwtUserId(access);

    _pendingTicket = null;
    pendingExpiresAt = null;
    pinLockedSeconds = 0;
    pinResetRequired = false;
    remainingUntilReset = null;
    _forcePinOnLocked = false;
    currentUser = user;
    message = null;

    await tokens.saveVerifiedSession(access, refresh, userId: uid);
    if (uid != null && uid.isNotEmpty) {
      await vault.bindUser(uid);
    }
    await vault.setPin(pin);
    if (enableBiometric) {
      await vault.setBiometric(true);
    }

    // B1.3: Đặt mốc vừa mở khóa để không hỏi PIN lần thứ hai ngay sau khi đăng nhập.
    _justUnlockedAt = DateTime.now();
    _backgroundAt = null;

    if (needsConsentForUser(user)) {
      _set(SessionStatus.consentGate);
      return;
    }
    await _enterReady();
  }

  /// Gọi từ AppData sau khi tải `/me` nếu phát hiện tài khoản cũ chưa đồng ý phiên bản tối thiểu (A4-e).
  void checkLoadedProfileConsent(Map<String, dynamic>? me) {
    if (me == null) return;
    currentUser = me;
    if (status == SessionStatus.ready && needsConsentForUser(me)) {
      _set(SessionStatus.consentGate);
    }
  }

  /// Hoàn tất màn cổng đồng ý (A4-e) để vào ứng dụng.
  Future<void> completeConsentGate({
    required String legalVersion,
    required String docSha256,
    String appVersion = '1.0.0+1',
    String locale = 'vi',
    int minAge = 16,
  }) async {
    await api.post('/consents', {
      'purposes': ['terms_and_privacy', 'age_confirmation'],
      'granted': true,
      'legal_version': legalVersion,
      'doc_sha256': docSha256,
      'app_version': appVersion,
      'locale': locale,
      'source': 'consent_gate',
      'min_age': minAge,
    });
    currentUser = {
      ...?currentUser,
      'terms_version': legalVersion,
      'terms_accepted_at': DateTime.now().toUtc().toIso8601String(),
      'age_verified_at': DateTime.now().toUtc().toIso8601String(),
    };
    await _enterReady();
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
    // B1.3: Vừa mới nhập PIN đăng nhập xong (trong vòng 3 giây) thì không khóa chồng lần nữa.
    if (_justUnlockedAt != null &&
        DateTime.now().difference(_justUnlockedAt!) < const Duration(seconds: 3)) {
      return false;
    }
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
        if (!Vault.authenticating && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
          _setObscured(true);
        }
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _backgroundAt ??= DateTime.now();
        if (!Vault.authenticating) _setObscured(true);
      case AppLifecycleState.resumed:
        if (status == SessionStatus.awaitingPin) {
          _setObscured(false);
          expirePendingIfNeeded();
          return;
        }
        final since = _backgroundAt;
        _backgroundAt = null;
        if (status == SessionStatus.ready &&
            since != null &&
            DateTime.now().difference(since) > AppConfig.lockAfter) {
          _setObscured(true);
          lockNow().whenComplete(() => _setObscured(false));
        } else {
          _setObscured(false);
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Đăng xuất: hủy refresh token ở server, xóa token, cờ phiên PIN và bộ nhớ đệm cục bộ.
  /// Mã PIN gắn với tài khoản trên máy chủ (và bản băm dự phòng cục bộ) được giữ nguyên.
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
      _pendingTicket = null;
      pendingExpiresAt = null;
      currentUser = null;
      pinLockedSeconds = 0;
      pinResetRequired = false;
      remainingUntilReset = null;
      _forcePinOnLocked = false;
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
      '/system/app/Superuser.apk',
      '/sbin/su',
      '/system/bin/su',
      '/system/xbin/su',
      '/data/local/xbin/su',
      '/data/local/bin/su',
      '/system/sd/xbin/su',
      '/su/bin/su',
      '/data/adb/magisk',
      '/Applications/Cydia.app',
      '/Library/MobileSubstrate/MobileSubstrate.dylib',
      '/bin/bash',
      '/usr/sbin/sshd',
      '/etc/apt',
      '/private/var/lib/apt/',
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
