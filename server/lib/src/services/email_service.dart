import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/config.dart';

class SimulatedEmail {
  final String to;
  final String subject;
  final String code;
  final DateTime sentAt;
  const SimulatedEmail({
    required this.to,
    required this.subject,
    required this.code,
    required this.sentAt,
  });
}

/// Dịch vụ gửi email xác minh đặt lại mã PIN (B5):
/// - Mặc định chạy ở chế độ MÔ PHỎNG HỌC THUẬT (`simulate`, miễn phí 100%, không gửi dữ liệu sang bên thứ ba):
///   ghi hộp thư mô phỏng ra log máy chủ + file `storage/simulated_mailbox.log` (đã gitignore).
///   Mã OTP không bao giờ trả về trong HTTP response để đảm bảo mật khẩu đơn thuần không thể tự lấy mã.
/// - Nếu cấu hình `BREVO_API_KEY` và `EMAIL_FROM` trong `.env`, gửi email thật qua HTTPS Brevo REST API.
class EmailService {
  final Config config;
  void Function(SimulatedEmail mail)? onSimulatedSend;

  EmailService(this.config, {this.onSimulatedSend});

  bool get isRealEmailConfigured =>
      config.brevoApiKey.isNotEmpty && config.emailFrom.isNotEmpty;

  static String maskEmail(String email) {
    final at = email.indexOf('@');
    if (at <= 1) return '***${at >= 0 ? email.substring(at) : ''}';
    final local = email.substring(0, at);
    final domain = email.substring(at);
    if (local.length == 2) return '${local[0]}*$domain';
    return '${local[0]}${'*' * (local.length - 2).clamp(2, 5)}${local[local.length - 1]}$domain';
  }

  /// Trả về phương thức chuyển phát thực tế: `'email'` hoặc `'simulated'`.
  Future<String> sendPinResetCode({required String toEmail, required String code}) async {
    const subject = '[SmartSpend] Mã xác minh đặt lại mã PIN';
    if (isRealEmailConfigured) {
      final res = await http.post(
        Uri.parse('https://api.brevo.com/v3/smtp/email'),
        headers: {
          'accept': 'application/json',
          'content-type': 'application/json',
          'api-key': config.brevoApiKey,
        },
        body: jsonEncode({
          'sender': {'name': 'SmartSpend', 'email': config.emailFrom},
          'to': [
            {'email': toEmail}
          ],
          'subject': subject,
          'textContent':
              'Mã xác minh đặt lại mã PIN SmartSpend của bạn là: $code (có hiệu lực trong 10 phút).\n'
                  'Nếu bạn không yêu cầu đặt lại mã PIN, vui lòng bỏ qua email này và kiểm tra bảo mật tài khoản.',
        }),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return 'email';
      }
      stderr.writeln('[email] Brevo trả mã ${res.statusCode}, chuyển sang hộp thư mô phỏng cục bộ');
    }

    final now = DateTime.now().toUtc();
    final banner = [
      '============================================================',
      '[HỘP THƯ MÔ PHỎNG HỌC THUẬT - SMARTSPEND]',
      'Thời điểm (UTC): ${now.toIso8601String()}',
      'Gửi tới        : $toEmail',
      'Tiêu đề        : $subject',
      'Mã xác minh    : $code (hiệu lực 10 phút)',
      '============================================================',
    ].join('\n');
    stdout.writeln(banner);

    try {
      final logFile = File(config.simulatedMailboxPath);
      await logFile.parent.create(recursive: true);
      await logFile.writeAsString('$banner\n', mode: FileMode.append, flush: true);
    } catch (_) {}

    onSimulatedSend?.call(SimulatedEmail(to: toEmail, subject: subject, code: code, sentAt: now));
    return 'simulated';
  }
}
