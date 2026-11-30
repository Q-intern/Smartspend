import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as c;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import 'token_store.dart';

/// Kho khóa trên thiết bị (2.1 & Mục 9):
/// - Mọi khóa PIN và khóa dữ liệu được tách riêng theo ID tài khoản (`u:<userId>:...`) trong Keychain/Keystore,
///   để tài khoản B đăng nhập sau tài khoản A không bao giờ dùng nhầm PIN của A.
/// - PIN không bao giờ lưu thuần văn bản: chỉ lưu bản băm PBKDF2-HMAC-SHA256 có muối ngẫu nhiên 16 byte.
/// - Tự động chuyển tiếp tương thích ngược cho phiên cũ chưa có tiền tố `u:<userId>:` để người dùng cũ không mất PIN.
class Vault {
  static const _s = TokenStore.storage;
  static const _kPinSalt = 'pin_salt';
  static const _kPinHash = 'pin_hash';
  static const _kWrapSalt = 'wrap_salt';
  static const _kWrapped = 'wrapped_key';
  static const _kBio = 'bio_key';
  static const _kPlain = 'plain_key';
  static const _kKeystore = 'keystore_key';
  static const _kFails = 'pin_fails';
  static const _kLockUntil = 'pin_lock_until_ms';
  static const _allSubKeys = [
    _kPinSalt,
    _kPinHash,
    _kWrapSalt,
    _kWrapped,
    _kBio,
    _kPlain,
    _kKeystore,
    _kFails,
    _kLockUntil,
  ];

  final _aes = AesGcm.with256bits();
  static const kdfIterations = kIsWeb ? 20000 : 60000;
  final int iterations;
  final _auth = LocalAuthentication();

  Vault({this.iterations = kdfIterations});

  static bool authenticating = false;

  String? _userId;
  String? get currentUserId => _userId;

  String _key(String base) => (_userId == null || _userId!.isEmpty) ? base : 'u:$_userId:$base';

  /// Gắn kho khóa với tài khoản [userId]. Nếu thiết bị đang còn khóa phiên bản cũ (chưa gắn userId)
  /// và tài khoản này chưa có khóa riêng, tự di chuyển sang không gian khóa của [userId] để không mất PIN cũ.
  Future<void> bindUser(String userId) async {
    if (_userId != userId) {
      _dataKey = null;
      _userId = userId;
    }
    final hasScoped = await _s.read(key: _key(_kWrapped)) != null || await _s.read(key: _key(_kPlain)) != null;
    if (!hasScoped) {
      final legacyWrapped = await _s.read(key: _kWrapped);
      final legacyPlain = await _s.read(key: _kPlain);
      if (legacyWrapped != null || legacyPlain != null) {
        for (final k in _allSubKeys) {
          final v = await _s.read(key: k);
          if (v != null) {
            await _s.write(key: _key(k), value: v);
            await _s.delete(key: k);
          }
        }
      }
    }
  }

  /// Dùng tạm không gian khóa cũ khi khởi động ngoại tuyến trước khi xác định được ID tài khoản.
  void useLegacyFallback() {
    _userId = null;
  }

  Future<bool> _osAuth(String reason) async {
    authenticating = true;
    try {
      return await _auth.authenticate(localizedReason: reason);
    } finally {
      authenticating = false;
    }
  }

  SecretKey? _dataKey;
  bool get isUnlocked => _dataKey != null;

  static List<int> _random(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  Future<bool> hasPin() async => await _s.read(key: _key(_kWrapped)) != null;
  Future<bool> hasLockDisabled() async => await _s.read(key: _key(_kPlain)) != null;
  Future<bool> biometricEnabled() async => await _s.read(key: _key(_kBio)) != null;

  Future<bool> biometricAvailable() async {
    if (kIsWeb) return false;
    try {
      return await _auth.canCheckBiometrics && await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  Future<SecretKey> _derive(String pin, List<int> salt) async {
    final args = <Object>[utf8.encode(pin), salt, iterations];
    final bytes = iterations <= 5000 ? pbkdf2Sha256(args) : await compute(pbkdf2Sha256, args);
    return SecretKey(bytes);
  }

  /// Thiết lập (hoặc đổi) PIN cho tài khoản hiện tại. Khóa dữ liệu hiện tại giữ nguyên để không mất dữ liệu đệm.
  Future<void> setPin(String pin) async {
    _dataKey ??= SecretKey(_random(32));
    final raw = await _dataKey!.extractBytes();
    final pinSalt = _random(16), wrapSalt = _random(16);
    final hash = await (await _derive(pin, pinSalt)).extractBytes();
    final wrapKey = await _derive(pin, wrapSalt);
    final box = await _aes.encrypt(raw, secretKey: wrapKey);
    await _s.write(key: _key(_kPinSalt), value: base64.encode(pinSalt));
    await _s.write(key: _key(_kPinHash), value: base64.encode(hash));
    await _s.write(key: _key(_kWrapSalt), value: base64.encode(wrapSalt));
    await _s.write(key: _key(_kWrapped), value: base64.encode(box.concatenation()));
    await _s.write(key: _key(_kKeystore), value: base64.encode(raw));
    await _s.delete(key: _key(_kPlain));
    await _s.delete(key: _key(_kFails));
    await _s.delete(key: _key(_kLockUntil));
  }

  /// Mở khóa kho dữ liệu sau khi người dùng vừa xác thực mật khẩu thành công với máy chủ
  /// (để vào thẳng app mà không bắt nhập lại PIN sau màn mật khẩu).
  Future<void> unlockAfterPasswordAuth() async {
    final stored = await _s.read(key: _key(_kKeystore));
    if (stored != null) {
      _dataKey = SecretKey(base64.decode(stored));
      return;
    }
    // Bản ghi PIN cũ chưa có _kKeystore: cấp khóa phiên từ nguồn ngẫu nhiên an toàn cho bộ nhớ đệm tạm.
    _dataKey ??= SecretKey(_random(32));
  }

  /// Trả về true nếu đúng PIN của tài khoản hiện tại.
  Future<bool> unlockWithPin(String pin) async {
    final lockSec = await localLockRemainingSeconds();
    if (lockSec > 0) return false;
    final salt = await _s.read(key: _key(_kPinSalt));
    final hash = await _s.read(key: _key(_kPinHash));
    final wrapSalt = await _s.read(key: _key(_kWrapSalt));
    final wrapped = await _s.read(key: _key(_kWrapped));
    if (salt == null || hash == null || wrapSalt == null || wrapped == null) return false;
    final h = await (await _derive(pin, base64.decode(salt))).extractBytes();
    if (!_constEq(h, base64.decode(hash))) {
      final next = await failedAttempts() + 1;
      await _s.write(key: _key(_kFails), value: '$next');
      final dur = localLockDurationFor(next);
      if (dur > 0) {
        final until = DateTime.now().add(Duration(seconds: dur)).millisecondsSinceEpoch;
        await _s.write(key: _key(_kLockUntil), value: '$until');
      }
      return false;
    }
    try {
      final box = SecretBox.fromConcatenation(base64.decode(wrapped), nonceLength: 12, macLength: 16);
      final raw = await _aes.decrypt(box, secretKey: await _derive(pin, base64.decode(wrapSalt)));
      _dataKey = SecretKey(raw);
      await _s.write(key: _key(_kKeystore), value: base64.encode(raw));
      await _s.delete(key: _key(_kFails));
      await _s.delete(key: _key(_kLockUntil));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Thời gian khóa lũy tiến đồng nhất với máy chủ (B4).
  static int localLockDurationFor(int failedCount) {
    if (failedCount < 5) return 0;
    return switch (failedCount) {
      5 => 30,
      6 => 60,
      7 => 300,
      8 => 900,
      9 => 3600,
      _ => -1,
    };
  }

  Future<int> localLockRemainingSeconds() async {
    final raw = await _s.read(key: _key(_kLockUntil));
    final ms = int.tryParse(raw ?? '');
    if (ms == null) return 0;
    final diffMs = ms - DateTime.now().millisecondsSinceEpoch;
    if (diffMs <= 0) {
      await _s.delete(key: _key(_kLockUntil));
      return 0;
    }
    return (diffMs / 1000).ceil();
  }

  Future<int> failedAttempts() async => int.tryParse(await _s.read(key: _key(_kFails)) ?? '') ?? 0;

  Future<void> resetFailedAttempts() async {
    await _s.delete(key: _key(_kFails));
    await _s.delete(key: _key(_kLockUntil));
  }

  Future<bool> unlockWithBiometric() async {
    if (!await biometricEnabled()) return false;
    try {
      final ok = await _osAuth('Xác thực để mở SmartSpend');
      if (!ok) return false;
      final raw = await _s.read(key: _key(_kBio));
      if (raw == null) return false;
      _dataKey = SecretKey(base64.decode(raw));
      await _s.delete(key: _key(_kFails));
      return true;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setBiometric(bool on) async {
    if (!isUnlocked) return false;
    if (!on) {
      await _s.delete(key: _key(_kBio));
      return true;
    }
    try {
      final ok = await _osAuth('Xác thực để bật mở khóa bằng sinh trắc học');
      if (!ok) return false;
    } catch (_) {
      return false;
    }
    await _s.write(key: _key(_kBio), value: base64.encode(await _dataKey!.extractBytes()));
    return true;
  }

  Future<void> disableLock() async {
    if (!isUnlocked) return;
    await _s.write(key: _key(_kPlain), value: base64.encode(await _dataKey!.extractBytes()));
    for (final k in [_kBio, _kFails, _kLockUntil]) {
      await _s.delete(key: _key(k));
    }
  }

  Future<void> enableLock() async {
    await _s.delete(key: _key(_kPlain));
  }

  Future<bool> unlockWithoutLock() async {
    final raw = await _s.read(key: _key(_kPlain));
    if (raw == null) return false;
    _dataKey = SecretKey(base64.decode(raw));
    return true;
  }

  void lock() => _dataKey = null;

  /// Xóa khóa PIN của tài khoản hiện tại (dùng khi người dùng chủ động chọn "Quên PIN? Đăng nhập lại" hoặc nhập sai quá 5 lần).
  /// Đăng xuất thông thường KHÔNG gọi hàm này để giữ nguyên mã PIN cho lần đăng nhập sau.
  Future<void> wipe() async {
    _dataKey = null;
    for (final k in _allSubKeys) {
      await _s.delete(key: _key(k));
    }
  }

  Future<List<int>> encrypt(List<int> data) async {
    final key = _dataKey;
    if (key == null) throw StateError('Ứng dụng đang khóa');
    return (await _aes.encrypt(data, secretKey: key)).concatenation();
  }

  Future<List<int>> decrypt(List<int> data) async {
    final key = _dataKey;
    if (key == null) throw StateError('Ứng dụng đang khóa');
    return _aes.decrypt(SecretBox.fromConcatenation(data, nonceLength: 12, macLength: 16), secretKey: key);
  }

  static bool _constEq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var r = 0;
    for (var i = 0; i < a.length; i++) {
      r |= a[i] ^ b[i];
    }
    return r == 0;
  }
}

/// PBKDF2-HMAC-SHA256 (RFC 8018), trả về khóa 32 byte. Tham số: [mật khẩu, salt, số vòng lặp].
List<int> pbkdf2Sha256(List<Object> args) {
  final password = args[0] as List<int>;
  final salt = args[1] as List<int>;
  final iterations = args[2] as int;
  final hmac = c.Hmac(c.sha256, password);
  var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final t = List<int>.from(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < t.length; j++) {
      t[j] ^= u[j];
    }
  }
  return t;
}
