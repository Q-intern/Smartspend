import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:bcrypt/bcrypt.dart';
import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

import 'config.dart';

final _rnd = Random.secure();

/// Chuỗi ngẫu nhiên an toàn dạng hex.
String randomHex(int bytes) =>
    List.generate(bytes, (_) => _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

/// Mã xác minh 6 chữ số ngẫu nhiên an toàn mật mã.
String randomDigits(int length) => List.generate(length, (_) => _rnd.nextInt(10).toString()).join();

String sha256Hex(String s) => sha256.convert(utf8.encode(s)).toString();

/// So sánh hằng thời gian cho hai chuỗi mã băm/mã xác minh để chống tấn công đo thời gian.
bool constEqString(String a, String b) {
  final ba = utf8.encode(a);
  final bb = utf8.encode(b);
  var diff = ba.length ^ bb.length;
  final len = min(ba.length, bb.length);
  for (var i = 0; i < len; i++) {
    diff |= ba[i] ^ bb[i];
  }
  return diff == 0;
}

/// Băm mật khẩu bằng bcrypt (có salt). Chạy trong isolate riêng để không chặn server.
Future<String> hashPassword(String pw) =>
    Isolate.run(() => BCrypt.hashpw(pw, BCrypt.gensalt(logRounds: 10)));

Future<bool> verifyPassword(String pw, String hash) => Isolate.run(() {
      try {
        return BCrypt.checkpw(pw, hash);
      } catch (_) {
        return false;
      }
    });

/// Băm mã PIN 6 số bằng bcrypt có muối riêng trên máy chủ (B3).
Future<String> hashPin(String pin) =>
    Isolate.run(() => BCrypt.hashpw(pin, BCrypt.gensalt(logRounds: 10)));

Future<bool> verifyPin(String pin, String hash) => Isolate.run(() {
      try {
        return BCrypt.checkpw(pin, hash);
      } catch (_) {
        return false;
      }
    });

/// Bản băm giả để so sánh hằng thời gian khi bản ghi không tồn tại.
final Future<String> dummyHash = hashPassword('khong-phai-mat-khau-that-123');

/// Kiểm tra mã PIN 6 số khi tạo mới / đặt lại.
String? pinProblem(String pin, {bool checkWeak = true}) {
  if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
    return 'Mã PIN phải gồm đúng 6 chữ số';
  }
  if (checkWeak &&
      (RegExp(r'^(\d)\1{5}$').hasMatch(pin) ||
          '0123456789'.contains(pin) ||
          '9876543210'.contains(pin))) {
    return 'Mã PIN quá dễ đoán, hãy chọn mã khác';
  }
  return null;
}

/// Thời gian khóa lũy tiến theo số lần nhập sai PIN liên tiếp (B4):
/// - Lần 5: 30 giây
/// - Lần 6: 1 phút (60s)
/// - Lần 7: 5 phút (300s)
/// - Lần 8: 15 phút (900s)
/// - Lần 9: 1 giờ (3600s)
/// - Từ lần 10 trở lên: trả về -1 (hủy phiên và buộc "Quên mã PIN").
int pinLockDurationSeconds(int failedCount) {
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

/// Mật khẩu tối thiểu 8 ký tự, có cả chữ và số; tối đa 72 byte (giới hạn bcrypt).
String? passwordProblem(String pw) {
  if (pw.length < 8) return 'Mật khẩu tối thiểu 8 ký tự';
  if (utf8.encode(pw).length > 72) return 'Mật khẩu quá dài';
  if (!RegExp(r'[A-Za-zÀ-ỹ]').hasMatch(pw) || !RegExp(r'\d').hasMatch(pw)) {
    return 'Mật khẩu phải gồm cả chữ và số';
  }
  return null;
}

class JwtService {
  final Config config;
  JwtService(this.config);

  /// Cấp access token đầy đủ (chỉ cấp SAU KHI đã tạo hoặc xác thực đúng mã PIN).
  String issueAccess(String userId) {
    final jwt = JWT({'typ': 'access', 'pin_verified': true}, subject: userId, issuer: 'smartspend');
    return jwt.sign(SecretKey(config.jwtSecret),
        algorithm: JWTAlgorithm.HS256, expiresIn: config.accessTtl);
  }

  /// Trả về userId nếu access token hợp lệ và đã qua bước PIN, ngược lại null.
  String? verifyAccess(String token) {
    try {
      final jwt = JWT.verify(token, SecretKey(config.jwtSecret), issuer: 'smartspend');
      final p = jwt.payload;
      if (p is! Map || p['typ'] != 'access') return null;
      return jwt.subject;
    } catch (_) {
      return null;
    }
  }

  /// Cấp vé chờ PIN (hiệu lực đúng 5 phút theo B2; KHÔNG gọi được bất kỳ API dữ liệu người dùng nào).
  String issuePinTicket(
    String userId, {
    required String mode, // 'verify' | 'setup'
    String? deviceName,
    Duration ttl = const Duration(minutes: 5),
  }) {
    final jwt = JWT(
      {
        'typ': 'pin_pending',
        'mode': mode,
        if (deviceName != null) 'dev': deviceName,
      },
      subject: userId,
      issuer: 'smartspend',
    );
    return jwt.sign(SecretKey(config.jwtSecret), algorithm: JWTAlgorithm.HS256, expiresIn: ttl);
  }

  ({String userId, String mode, String? deviceName})? verifyPinTicket(String token) {
    try {
      final jwt = JWT.verify(token, SecretKey(config.jwtSecret), issuer: 'smartspend');
      final p = jwt.payload;
      if (p is! Map || p['typ'] != 'pin_pending' || jwt.subject == null) return null;
      final mode = p['mode'] as String? ?? 'verify';
      final dev = p['dev'] as String?;
      return (userId: jwt.subject!, mode: mode, deviceName: dev);
    } catch (_) {
      return null;
    }
  }

  /// Vé một lần (5 phút) để đặt PIN mới sau khi đã xác minh mã OTP email ở luồng Quên PIN.
  String issuePinResetToken(String userId, String resetId, {String? deviceName}) {
    final jwt = JWT(
      {
        'typ': 'pin_reset',
        'rid': resetId,
        if (deviceName != null) 'dev': deviceName,
      },
      subject: userId,
      issuer: 'smartspend',
    );
    return jwt.sign(SecretKey(config.jwtSecret),
        algorithm: JWTAlgorithm.HS256, expiresIn: const Duration(minutes: 5));
  }

  /// Vé chờ mã xác minh email (10 phút) cho luồng Quên mật khẩu.
  /// Loại `code_pending` tách riêng với vé chờ PIN để vé này không thể dùng ở bước nhập PIN.
  String issueCodeTicket(String userId, String purpose, String codeId) {
    final jwt = JWT(
      {'typ': 'code_pending', 'purpose': purpose, 'rid': codeId},
      subject: userId,
      issuer: 'smartspend',
    );
    return jwt.sign(SecretKey(config.jwtSecret), algorithm: JWTAlgorithm.HS256, expiresIn: const Duration(minutes: 10));
  }

  ({String userId, String codeId})? verifyCodeTicket(String token, String purpose) {
    try {
      final jwt = JWT.verify(token, SecretKey(config.jwtSecret), issuer: 'smartspend');
      final p = jwt.payload;
      if (p is! Map ||
          p['typ'] != 'code_pending' ||
          p['purpose'] != purpose ||
          jwt.subject == null ||
          p['rid'] is! String) {
        return null;
      }
      return (userId: jwt.subject!, codeId: p['rid'] as String);
    } catch (_) {
      return null;
    }
  }

  ({String userId, String resetId, String? deviceName})? verifyPinResetToken(String token) {
    try {
      final jwt = JWT.verify(token, SecretKey(config.jwtSecret), issuer: 'smartspend');
      final p = jwt.payload;
      if (p is! Map || p['typ'] != 'pin_reset' || jwt.subject == null || p['rid'] is! String) {
        return null;
      }
      return (userId: jwt.subject!, resetId: p['rid'] as String, deviceName: p['dev'] as String?);
    } catch (_) {
      return null;
    }
  }
}
