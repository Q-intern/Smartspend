import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Các hằng số, token `[CẦN ĐIỀN: ...]` và hàm băm thuần Dart (không phụ thuộc `dart:ui`)
/// để vừa dùng trong ứng dụng Flutter vừa chạy trực tiếp bằng `dart run tool/check_legal_tokens.dart`.
class LegalTokens {
  LegalTokens._();

  // --- Phiên bản & tham số hiệu lực ---
  static const String legalVersion = '2026-12-06';
  static const String minConsentVersion = '2026-11-30';
  static const String appVersion = '1.0.0+1';
  static const int minAge = 16;
  static const int noticeDays = 15;

  /// Để rỗng nếu chưa ấn định ngày phát hành chính thức -> tự sinh token [CẦN ĐIỀN: ...].
  static const String rawEffectiveDate = '';

  // --- Thông tin bên vận hành (điền giá trị thật trước khi phát hành) ---
  static const String rawOperatorName = '';
  static const String rawOperatorLegalId = '';
  static const String rawOperatorAddress = '';
  static const String rawContactEmail = '';
  static const String rawContactPhone = '';
  static const String rawDpoContact = '';

  static String _orToken(String raw, String tokenLabel) =>
      raw.trim().isEmpty ? '[CẦN ĐIỀN: $tokenLabel]' : raw.trim();

  static String get legalEffectiveDate =>
      _orToken(rawEffectiveDate, 'Ngày có hiệu lực của văn bản pháp lý');
  static String get operatorName =>
      _orToken(rawOperatorName, 'Tên bên vận hành (cá nhân/doanh nghiệp)');
  static String get operatorLegalId =>
      _orToken(rawOperatorLegalId, 'Loại hình và mã số (MST/ĐKKD)');
  static String get operatorAddress =>
      _orToken(rawOperatorAddress, 'Địa chỉ liên hệ của bên vận hành');
  static String get contactEmail =>
      _orToken(rawContactEmail, 'Email liên hệ về dữ liệu cá nhân và khiếu nại');
  static String get contactPhone =>
      _orToken(rawContactPhone, 'Số điện thoại liên hệ');
  static String get dpoContact =>
      _orToken(rawDpoContact, 'Đầu mối/nhân sự phụ trách bảo vệ dữ liệu cá nhân');

  static const String termsAssetPath = 'assets/legal/terms.vi.md';
  static const String privacyAssetPath = 'assets/legal/privacy.vi.md';

  static Map<String, String> get placeholders => {
        '{{LEGAL_VERSION}}': legalVersion,
        '{{LEGAL_EFFECTIVE_DATE}}': legalEffectiveDate,
        '{{MIN_CONSENT_VERSION}}': minConsentVersion,
        '{{MIN_AGE}}': '$minAge',
        '{{NOTICE_DAYS}}': '$noticeDays',
        '{{OPERATOR_NAME}}': operatorName,
        '{{OPERATOR_LEGAL_ID}}': operatorLegalId,
        '{{OPERATOR_ADDRESS}}': operatorAddress,
        '{{CONTACT_EMAIL}}': contactEmail,
        '{{CONTACT_PHONE}}': contactPhone,
        '{{DPO_CONTACT}}': dpoContact,
      };

  static String renderTemplate(String template, [Map<String, String>? custom]) {
    var out = template;
    (custom ?? placeholders).forEach((key, value) {
      out = out.replaceAll(key, value);
    });
    return out;
  }

  static List<String> findUnfilledTokens([Iterable<String> renderedDocs = const []]) {
    final re = RegExp(r'\[CẦN ĐIỀN:[^\]]+\]');
    final found = <String>{};
    for (final v in placeholders.values) {
      for (final m in re.allMatches(v)) {
        found.add(m.group(0)!);
      }
    }
    for (final doc in renderedDocs) {
      for (final m in re.allMatches(doc)) {
        found.add(m.group(0)!);
      }
    }
    return found.toList()..sort();
  }

  static String sha256OfText(String text) =>
      sha256.convert(utf8.encode(text.replaceAll('\r\n', '\n'))).toString();

  static const String aiConsentDisclosureText =
      'Khi bạn dùng tính năng AI đám mây ("Nhập nhanh bằng AI", "Hỏi AI về chi tiêu", "Quét hóa đơn, ảnh chụp màn hình" hoặc gợi ý phân tích), '
      'câu văn bản bạn nhập cùng tên danh mục/tên ví, ảnh hóa đơn hoặc ảnh chụp màn hình bạn chọn cho AI đọc '
      '(đã thu nhỏ và xóa thông tin vị trí chụp; máy chủ không lưu lại ảnh), hoặc số liệu thống kê tổng hợp theo danh mục sẽ được gửi qua '
      'kết nối mã hóa tới Google LLC (dịch vụ Google Gemini API, đặt tại Hoa Kỳ / hạ tầng ngoài Việt Nam) chỉ để trả '
      'về bản nháp hoặc gợi ý cho bạn. Họ tên, email, số điện thoại và số dư ví không được gửi đi. '
      'Nếu bạn chọn "Không dùng", ứng dụng vẫn hoạt động bình thường với bộ phân tích quy tắc nội bộ trên máy chủ.';

  static String get aiConsentDocSha256 => sha256OfText(aiConsentDisclosureText);

  static const String pushConsentDisclosureText =
      'Khi bật thông báo đẩy, ứng dụng khởi tạo Firebase Cloud Messaging (Google LLC, máy chủ ngoài Việt Nam) '
      'và gửi mã định danh nhận thông báo của thiết bị (push_token) cùng tiêu đề cảnh báo (không chứa số tiền cụ thể) '
      'để báo nhắc ngân sách trên thiết bị của bạn.';

  static String get pushConsentDocSha256 => sha256OfText(pushConsentDisclosureText);
}
