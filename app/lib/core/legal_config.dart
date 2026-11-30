import 'package:flutter/services.dart' show rootBundle;

import 'legal_tokens.dart';
export 'legal_tokens.dart';

/// Cấu hình pháp lý tập trung tại MỘT nơi duy nhất (A3).
class LegalConfig {
  LegalConfig._();

  static const String legalVersion = LegalTokens.legalVersion;
  static const String minConsentVersion = LegalTokens.minConsentVersion;
  static const String appVersion = LegalTokens.appVersion;
  static const int minAge = LegalTokens.minAge;
  static const int noticeDays = LegalTokens.noticeDays;

  static const String rawContactEmail = LegalTokens.rawContactEmail;

  static String get legalEffectiveDate => LegalTokens.legalEffectiveDate;
  static String get operatorName => LegalTokens.operatorName;
  static String get operatorLegalId => LegalTokens.operatorLegalId;
  static String get operatorAddress => LegalTokens.operatorAddress;
  static String get contactEmail => LegalTokens.contactEmail;
  static String get contactPhone => LegalTokens.contactPhone;
  static String get dpoContact => LegalTokens.dpoContact;
  static bool get hasRealContactEmail => LegalTokens.hasRealContactEmail;

  static const String termsAssetPath = LegalTokens.termsAssetPath;
  static const String privacyAssetPath = LegalTokens.privacyAssetPath;
  static Map<String, String> get placeholders => LegalTokens.placeholders;

  static String renderTemplate(String template) => LegalTokens.renderTemplate(template);
  static List<String> findUnfilledTokens([Iterable<String> renderedDocs = const []]) =>
      LegalTokens.findUnfilledTokens(renderedDocs);
  static String sha256OfText(String text) => LegalTokens.sha256OfText(text);

  static const String aiConsentDisclosureText = LegalTokens.aiConsentDisclosureText;
  static String get aiConsentDocSha256 => LegalTokens.aiConsentDocSha256;
  static const String pushConsentDisclosureText = LegalTokens.pushConsentDisclosureText;
  static String get pushConsentDocSha256 => LegalTokens.pushConsentDocSha256;

  static String? _cachedTerms;
  static String? _cachedPrivacy;
  static String? _cachedCombinedSha256;

  static Future<String> loadTerms() async {
    return _cachedTerms ??= renderTemplate(await rootBundle.loadString(termsAssetPath));
  }

  static Future<String> loadPrivacy() async {
    return _cachedPrivacy ??= renderTemplate(await rootBundle.loadString(privacyAssetPath));
  }

  static Future<String> loadCombinedDocSha256() async {
    if (_cachedCombinedSha256 != null) return _cachedCombinedSha256!;
    final t = await loadTerms();
    final p = await loadPrivacy();
    _cachedCombinedSha256 = sha256OfText('TERMS:$legalVersion\n$t\n---\nPRIVACY:$legalVersion\n$p');
    return _cachedCombinedSha256!;
  }
}
