// Script kiểm tra trước khi phát hành (A3 & A6):
// Chạy trong thư mục `app`: `dart run tool/check_legal_tokens.dart`
// Liệt kê mọi token `[CẦN ĐIỀN: ...]` còn sót trong cấu hình pháp lý & 2 văn bản Markdown,
// và trả mã thoát != 0 (exit code 1) nếu chưa điền đủ thông tin bên vận hành.
import 'dart:io';

import 'package:smartspend/core/legal_tokens.dart';

class LegalTokenAuditResult {
  final List<String> missingTokens;
  final List<String> placeholderRemnants;

  const LegalTokenAuditResult({
    required this.missingTokens,
    required this.placeholderRemnants,
  });

  bool get ok => missingTokens.isEmpty && placeholderRemnants.isEmpty;
}

LegalTokenAuditResult auditLegalFiles({
  required String termsTemplate,
  required String privacyTemplate,
  Map<String, String>? customPlaceholders,
}) {
  final map = customPlaceholders ?? LegalTokens.placeholders;
  final terms = LegalTokens.renderTemplate(termsTemplate, map);
  final privacy = LegalTokens.renderTemplate(privacyTemplate, map);

  final tokenRe = RegExp(r'\[CẦN ĐIỀN:[^\]]+\]');
  final missing = <String>{};
  for (final doc in [terms, privacy, ...map.values]) {
    for (final m in tokenRe.allMatches(doc)) {
      missing.add(m.group(0)!);
    }
  }

  final badRemnants = <String>[];
  final legacyPlaceholder = '${'Nội dung'} sẽ được cập nhật';
  for (final entry in [('terms.vi.md', terms), ('privacy.vi.md', privacy)]) {
    if (entry.$2.contains(legacyPlaceholder)) {
      badRemnants.add('${entry.$1}: còn chuỗi giữ chỗ cũ');
    }
    final unresolvedVar = RegExp(r'\{\{[A-Z0-9_]+\}\}').firstMatch(entry.$2);
    if (unresolvedVar != null) {
      badRemnants.add('${entry.$1}: còn biến chưa thay thế ${unresolvedVar.group(0)}');
    }
  }

  return LegalTokenAuditResult(
    missingTokens: missing.toList()..sort(),
    placeholderRemnants: badRemnants,
  );
}

Future<int> runLegalTokenCli({
  String termsPath = 'assets/legal/terms.vi.md',
  String privacyPath = 'assets/legal/privacy.vi.md',
  Map<String, String>? customPlaceholders,
  StringSink? out,
  StringSink? err,
}) async {
  final outSink = out ?? stdout;
  final errSink = err ?? stderr;
  final termsFile = File(termsPath);
  final privacyFile = File(privacyPath);
  if (!await termsFile.exists() || !await privacyFile.exists()) {
    errSink.writeln('Lỗi: Không tìm thấy $termsPath hoặc $privacyPath (hãy chạy từ thư mục app/).');
    return 2;
  }

  final res = auditLegalFiles(
    termsTemplate: await termsFile.readAsString(),
    privacyTemplate: await privacyFile.readAsString(),
    customPlaceholders: customPlaceholders,
  );

  if (res.placeholderRemnants.isNotEmpty) {
    errSink.writeln('PHÁT HIỆN LỖI NỘI DUNG GIỮ CHỖ:');
    for (final e in res.placeholderRemnants) {
      errSink.writeln('  - $e');
    }
  }

  if (res.missingTokens.isNotEmpty) {
    errSink.writeln(
      'CHƯA SẴN SÀNG PHÁT HÀNH — Còn ${res.missingTokens.length} thông tin pháp lý [CẦN ĐIỀN] trong lib/core/legal_tokens.dart:',
    );
    for (final t in res.missingTokens) {
      errSink.writeln('  - $t');
    }
    return 1;
  }

  if (!res.ok) return 1;
  outSink.writeln('OK: Toàn bộ văn bản pháp lý đã điền đầy đủ thông tin, sẵn sàng phát hành.');
  return 0;
}

Future<void> main() async {
  exit(await runLegalTokenCli());
}
