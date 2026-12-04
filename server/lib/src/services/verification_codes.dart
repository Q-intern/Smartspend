import 'package:postgres/postgres.dart';

import '../core/db.dart';
import '../core/http.dart';
import '../core/security.dart';

/// Mã xác minh 6 số gửi qua email cho "Quên mật khẩu" và "Đổi email" (bảng verification_codes).
/// Giống mã Quên PIN: chỉ lưu bản băm SHA-256 có muối, hiệu lực 10 phút, sai 5 lần thì mã bị hủy.
class VerificationCodes {
  static const passwordReset = 'password_reset';
  static const emailChange = 'email_change';
  static const maxAttempts = 5;

  /// Tạo mã mới (vô hiệu các mã cũ chưa dùng cùng mục đích). Trả về id bản ghi và mã gốc để gửi email.
  static Future<({String id, String code})> create(
    Session s, {
    required String userId,
    required String purpose,
    required String targetEmail,
  }) async {
    final code = randomDigits(6);
    final salt = randomHex(16);
    await s.run(
      'UPDATE verification_codes SET used_at = now() WHERE user_id = @u AND purpose = @p AND used_at IS NULL',
      {'u': userId, 'p': purpose},
    );
    final r = await s.row(
      'INSERT INTO verification_codes (user_id, purpose, target_email, salt, code_hash, expires_at) '
      "VALUES (@u, @p, @e, @s, @h, now() + interval '10 minutes') RETURNING id",
      {'u': userId, 'p': purpose, 'e': targetEmail, 's': salt, 'h': sha256Hex('$salt:$code')},
    );
    return (id: r!['id'] as String, code: code);
  }

  /// Kiểm tra mã trong giao dịch đang mở. Đúng mã: đánh dấu đã dùng và trả về bản ghi.
  /// Sai mã: tăng số lần sai (đủ 5 lần thì hủy mã) và trả về [ApiError] để route ném ra sau khi giao dịch ghi xong.
  static Future<Object> consume(
    Session s, {
    required String userId,
    required String purpose,
    String? codeId,
    required String code,
  }) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      return ApiError.badRequest('Mã xác minh gồm đúng 6 chữ số', 'invalid_code');
    }
    final row = codeId != null
        ? await s.row(
            'SELECT id, target_email, salt, code_hash, attempts, used_at, (expires_at <= now()) AS expired '
            'FROM verification_codes WHERE id = @id AND user_id = @u AND purpose = @p FOR UPDATE',
            {'id': codeId, 'u': userId, 'p': purpose},
          )
        : await s.row(
            'SELECT id, target_email, salt, code_hash, attempts, used_at, (expires_at <= now()) AS expired '
            'FROM verification_codes WHERE user_id = @u AND purpose = @p AND used_at IS NULL '
            'ORDER BY created_at DESC LIMIT 1 FOR UPDATE',
            {'u': userId, 'p': purpose},
          );
    if (row == null || row['used_at'] != null || row['expired'] == true) {
      return ApiError(400, 'code_expired', 'Mã xác minh đã hết hạn hoặc không còn hiệu lực. Hãy gửi lại mã mới.');
    }
    final id = row['id'] as String;
    final attempts = (row['attempts'] as num).toInt();
    if (!constEqString(sha256Hex('${row['salt']}:$code'), row['code_hash'] as String)) {
      final next = attempts + 1;
      await s.run(
        'UPDATE verification_codes SET attempts = @a::smallint, '
        'used_at = CASE WHEN @a::int >= $maxAttempts THEN now() ELSE used_at END WHERE id = @id',
        {'a': next, 'id': id},
      );
      if (next >= maxAttempts) {
        return ApiError(429, 'code_exhausted', 'Bạn đã nhập sai mã xác minh 5 lần. Vui lòng yêu cầu gửi mã mới.');
      }
      return ApiError(400, 'invalid_code', 'Mã xác minh không đúng. Còn ${maxAttempts - next} lần thử.',
          {'remaining_attempts': maxAttempts - next});
    }
    await s.run('UPDATE verification_codes SET used_at = now(), verified_at = now() WHERE id = @id', {'id': id});
    return row;
  }
}
