import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/config.dart';

/// Dịch vụ gửi email: mã xác minh đặt lại mã PIN (B5), đặt lại mật khẩu, đổi email và thư thông báo.
/// - Mặc định chạy ở chế độ MÔ PHỎNG HỌC THUẬT (`simulate`, miễn phí 100%, không gửi dữ liệu sang bên thứ ba):
///   ghi hộp thư mô phỏng ra log máy chủ + file `storage/simulated_mailbox.log` (đã gitignore).
///   Mã OTP không bao giờ trả về trong HTTP response để đảm bảo mật khẩu đơn thuần không thể tự lấy mã.
/// - Nếu cấu hình `GMAIL_SCRIPT_URL` và `GMAIL_SCRIPT_SECRET`: gửi email thật bằng Gmail của chủ dự án qua một
///   Google Apps Script (gọi bằng HTTPS, nên chạy được trên Render Free vốn chặn cổng SMTP). Mã script: tool/gmail_relay.gs.
/// - Nếu cấu hình `BREVO_API_KEY` và `EMAIL_FROM`: gửi email thật qua HTTPS Brevo REST API.
/// - Cách nào cấu hình thì thử lần lượt (Gmail trước, Brevo sau); tất cả đều lỗi thì quay về hộp thư mô phỏng.
class EmailService {
  final Config config;
  final http.Client _http;

  EmailService(this.config, {http.Client? client}) : _http = client ?? http.Client();

  bool get _gmailConfigured => config.gmailScriptUrl.isNotEmpty && config.gmailScriptSecret.isNotEmpty;
  bool get _brevoConfigured => config.brevoApiKey.isNotEmpty && config.emailFrom.isNotEmpty;

  bool get isRealEmailConfigured => _gmailConfigured || _brevoConfigured;

  static String maskEmail(String email) {
    final at = email.indexOf('@');
    if (at <= 1) return '***${at >= 0 ? email.substring(at) : ''}';
    final local = email.substring(0, at);
    final domain = email.substring(at);
    if (local.length == 2) return '${local[0]}*$domain';
    return '${local[0]}${'*' * (local.length - 2).clamp(2, 5)}${local[local.length - 1]}$domain';
  }

  /// Trả về phương thức chuyển phát thực tế: `'email'` hoặc `'simulated'`.
  Future<String> sendPinResetCode({required String toEmail, required String code}) => _deliver(
        toEmail: toEmail,
        subject: '[SmartSpend] Mã xác minh đặt lại mã PIN',
        text: 'Mã xác minh đặt lại mã PIN SmartSpend của bạn là: $code (có hiệu lực trong 10 phút).\n'
            'Nếu bạn không yêu cầu đặt lại mã PIN, vui lòng bỏ qua email này và kiểm tra bảo mật tài khoản.',
        code: code,
      );

  /// Mã xác minh 6 số cho "Quên mật khẩu".
  Future<String> sendPasswordResetCode({required String toEmail, required String code}) => _deliver(
        toEmail: toEmail,
        subject: '[SmartSpend] Mã xác minh đặt lại mật khẩu',
        text: 'Mã xác minh đặt lại mật khẩu SmartSpend của bạn là: $code (có hiệu lực trong 10 phút).\n'
            'Nếu bạn không yêu cầu đặt lại mật khẩu, vui lòng bỏ qua email này. Mật khẩu hiện tại vẫn giữ nguyên.',
        code: code,
      );

  /// Mã xác minh 6 số gửi tới địa chỉ email MỚI khi người dùng đổi email.
  Future<String> sendEmailChangeCode({required String toEmail, required String code}) => _deliver(
        toEmail: toEmail,
        subject: '[SmartSpend] Xác minh địa chỉ email mới',
        text: 'Mã xác minh để dùng địa chỉ này cho tài khoản SmartSpend là: $code (có hiệu lực trong 10 phút).\n'
            'Nếu bạn không yêu cầu đổi email, vui lòng bỏ qua email này.',
        code: code,
      );

  /// Thư thông báo (không có mã), ví dụ báo cho email cũ biết tài khoản vừa đổi email hoặc đổi mật khẩu.
  Future<String> sendNotice({required String toEmail, required String subject, required String text}) =>
      _deliver(toEmail: toEmail, subject: '[SmartSpend] $subject', text: text);

  Future<String> _deliver({
    required String toEmail,
    required String subject,
    required String text,
    String? code,
  }) async {
    if (_gmailConfigured && await _sendViaGmailScript(toEmail, subject, text)) {
      return 'email';
    }
    if (_brevoConfigured) {
      try {
        final res = await _http
            .post(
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
                'textContent': text,
              }),
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          return 'email';
        }
        // Ghi kèm lý do Brevo trả về (vd 403 "account not yet activated", 401 "IP not authorized") để dễ xử lý.
        final reason = res.body.length > 300 ? res.body.substring(0, 300) : res.body;
        stderr.writeln('[email] Brevo trả mã ${res.statusCode}: $reason. Chuyển sang hộp thư mô phỏng');
      } catch (e) {
        stderr.writeln('[email] Không gửi được qua Brevo (${e.runtimeType}), chuyển sang hộp thư mô phỏng');
      }
    }

    return _simulate(toEmail: toEmail, subject: subject, text: text, code: code);
  }

  /// Gửi qua Google Apps Script (web app). Apps Script trả 302 chuyển hướng tới trang kết quả:
  /// thư đã được gửi ở lượt POST, lượt GET theo chuyển hướng chỉ để đọc kết quả {"ok": true}.
  Future<bool> _sendViaGmailScript(String toEmail, String subject, String text) async {
    try {
      var res = await _http
          .post(
            Uri.parse(config.gmailScriptUrl),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'secret': config.gmailScriptSecret,
              'to': toEmail,
              'subject': subject,
              'body': text,
            }),
          )
          .timeout(const Duration(seconds: 20));
      final location = res.headers['location'];
      if (res.statusCode >= 300 && res.statusCode < 400 && location != null) {
        res = await _http.get(Uri.parse(location)).timeout(const Duration(seconds: 15));
      }
      Object? data;
      try {
        data = jsonDecode(res.body);
      } catch (_) {}
      if (res.statusCode == 200 && data is Map && data['ok'] == true) return true;
      final reason = data is Map && data['error'] != null
          ? data['error'].toString()
          : (res.body.length > 200 ? res.body.substring(0, 200) : res.body);
      stderr.writeln('[email] Gmail Apps Script trả mã ${res.statusCode}: $reason');
    } catch (e) {
      stderr.writeln('[email] Không gọi được Gmail Apps Script (${e.runtimeType})');
    }
    return false;
  }

  Future<String> _simulate({
    required String toEmail,
    required String subject,
    required String text,
    String? code,
  }) async {
    final now = DateTime.now().toUtc();
    final banner = [
      '============================================================',
      '[HỘP THƯ MÔ PHỎNG HỌC THUẬT - SMARTSPEND]',
      'Thời điểm (UTC): ${now.toIso8601String()}',
      'Gửi tới        : $toEmail',
      'Tiêu đề        : $subject',
      if (code != null)
        'Mã xác minh    : $code (hiệu lực 10 phút)'
      else
        'Nội dung       : ${text.replaceAll('\n', ' ')}',
      '============================================================',
    ].join('\n');
    stdout.writeln(banner);

    try {
      final logFile = File(config.simulatedMailboxPath);
      await logFile.parent.create(recursive: true);
      await logFile.writeAsString('$banner\n', mode: FileMode.append, flush: true);
    } catch (_) {}

    return 'simulated';
  }
}
