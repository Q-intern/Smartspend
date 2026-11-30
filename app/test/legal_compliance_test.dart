import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/legal_config.dart';
import 'package:smartspend/core/push.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/legal_screens.dart';
import 'package:smartspend/state/app_data.dart';
import 'package:smartspend/state/session.dart';

import '../tool/check_legal_tokens.dart';

String _fakeJwt(String userId, {String typ = 'access'}) {
  String b64(Map<String, Object?> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': typ})}.${b64({'sub': userId, 'typ': typ})}.sig';
}

class _InMemoryCache extends SecureCache {
  _InMemoryCache(super.vault);
  @override
  Future<void> putBytes(String key, List<int> data) async {}
  @override
  Future<Uint8List?> getBytes(String key) async => null;
  @override
  Future<void> wipe() async {}
}

class _FakeLegalApi extends ApiClient {
  _FakeLegalApi(super.tokens);

  final List<Map<String, dynamic>> consentLedger = [];
  String? userTermsVersion; // null = tài khoản cũ chưa từng có bản ghi đồng ý
  String? userAgeVerifiedAt;

  @override
  Future<dynamic> post(String path, [Object? body]) => postWithBearer(path, body, tokens.accessToken);

  @override
  Future<dynamic> postWithBearer(String path, Object? body, String? bearerToken) async {
    final m = body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};
    if (path == '/auth/login') {
      return {
        'status': 'pin_required',
        'pin_status': 'required',
        'pin_ticket': _fakeJwt('u_legacy', typ: 'pin_pending'),
        'pin_ticket_expires_in': 300,
        'user': {
          'id': 'u_legacy',
          'full_name': 'Lê Thị Cũ',
          'email': 'cu@example.com',
          'has_pin': true,
          'terms_version': userTermsVersion,
          'terms_accepted_at': userTermsVersion == null ? null : '2025-01-01T00:00:00Z',
          'age_verified_at': userAgeVerifiedAt,
        },
      };
    }
    if (path == '/auth/pin/verify') {
      return {
        'user': {
          'id': 'u_legacy',
          'full_name': 'Lê Thị Cũ',
          'email': 'cu@example.com',
          'has_pin': true,
          'terms_version': userTermsVersion,
          'terms_accepted_at': userTermsVersion == null ? null : '2025-01-01T00:00:00Z',
          'age_verified_at': userAgeVerifiedAt,
        },
        'access_token': _fakeJwt('u_legacy', typ: 'access'),
        'refresh_token': 'rt_u_legacy_1',
        'expires_in': 1200,
      };
    }
    if (path == '/consents') {
      // Chỉ-thêm (append-only): mỗi thao tác đẩy thêm bản ghi mới vào danh sách, không ghi đè dòng cũ.
      final purposes = m['purposes'] is List
          ? List<String>.from(m['purposes'] as List)
          : <String>[m['purpose'] as String];
      for (final p in purposes) {
        consentLedger.add({
          'user_id': 'u_legacy',
          'purpose': p,
          'granted': m['granted'],
          'recorded_at': DateTime.now().toUtc().toIso8601String(),
          'legal_version': m['legal_version'],
          'doc_sha256': m['doc_sha256'],
          'app_version': m['app_version'],
          'locale': m['locale'],
          'source': m['source'],
        });
        if (p == 'terms_and_privacy' && m['granted'] == true) {
          userTermsVersion = m['legal_version'] as String;
        }
        if (p == 'age_confirmation' && m['granted'] == true) {
          userAgeVerifiedAt = DateTime.now().toUtc().toIso8601String();
        }
      }
      return {'recorded': consentLedger};
    }
    return <String, dynamic>{};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('A2, A3 & A6: Hai văn bản pháp lý đủ 100% tiêu đề mục bắt buộc, không còn chuỗi giữ chỗ và quét sạch toàn mã nguồn',
      () async {
    final terms = await LegalConfig.loadTerms();
    final privacy = await LegalConfig.loadPrivacy();
    final legacyPlaceholder = '${'Nội dung'} sẽ được cập nhật';

    expect(terms.contains('Phiên bản ${LegalConfig.legalVersion} · Có hiệu lực từ'), true);
    expect(privacy.contains('Phiên bản ${LegalConfig.legalVersion} · Có hiệu lực từ'), true);
    expect(terms.contains(legacyPlaceholder), false);
    expect(privacy.contains(legacyPlaceholder), false);
    expect(RegExp(r'\{\{[A-Z0-9_]+\}\}').hasMatch(terms), false, reason: 'Không còn biến template sót');
    expect(RegExp(r'\{\{[A-Z0-9_]+\}\}').hasMatch(privacy), false, reason: 'Không còn biến template sót');

    // Kiểm tra đủ 17 mục của Chính sách chia sẻ và bảo vệ dữ liệu cá nhân
    for (var i = 1; i <= 17; i++) {
      expect(RegExp('^## $i\\. ', multiLine: true).hasMatch(privacy), true, reason: 'Thiếu mục $i trong privacy.vi.md');
    }
    expect(privacy.contains('không mua bán dữ liệu cá nhân'), true);
    expect(privacy.contains('72 giờ'), true);
    expect(privacy.contains('02 ngày làm việc'), true);

    // Kiểm tra đủ 14 mục của Điều khoản sử dụng
    for (var i = 1; i <= 14; i++) {
      expect(RegExp('^## $i\\. ', multiLine: true).hasMatch(terms), true, reason: 'Thiếu mục $i trong terms.vi.md');
    }
    expect(terms.contains('không áp đặt phương thức trọng tài bắt buộc'), true);

    // Quét toàn bộ file trong app/lib để chắc chắn không còn chuỗi giữ chỗ cũ
    final libFiles = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
    for (final f in libFiles) {
      expect(f.readAsStringSync().contains(legacyPlaceholder), false, reason: 'Còn chuỗi giữ chỗ trong ${f.path}');
    }
  });

  test('A3 & A6: Script kiểm tra token trả lỗi (exit code != 0) khi còn [CẦN ĐIỀN] và báo OK khi đã điền đủ', () async {
    final termsRaw = await File('assets/legal/terms.vi.md').readAsString();
    final privacyRaw = await File('assets/legal/privacy.vi.md').readAsString();

    // 1. Mặc định chưa điền thông tin bên vận hành -> phát hiện đủ 7 token [CẦN ĐIỀN]
    final missingAudit = auditLegalFiles(termsTemplate: termsRaw, privacyTemplate: privacyRaw);
    expect(missingAudit.ok, false);
    expect(missingAudit.missingTokens.length, 7);

    // Chạy hàm CLI `runLegalTokenCli` -> phải trả exitCode == 1 và liệt kê đủ 7 token [CẦN ĐIỀN]
    final errBuf = StringBuffer();
    final outBuf = StringBuffer();
    final exitCodeMissing = await runLegalTokenCli(out: outBuf, err: errBuf);
    expect(exitCodeMissing, 1, reason: 'Script phải trả mã lỗi != 0 khi còn token [CẦN ĐIỀN]');
    expect(errBuf.toString(), contains('[CẦN ĐIỀN:'));

    // 2. Khi điền đủ toàn bộ trường -> exitCode == 0, 0 token thiếu
    final filledMap = {
      for (final k in LegalConfig.placeholders.keys) k: 'Giá trị thật ${k.replaceAll(RegExp(r'[{}]'), '')}',
    };
    final exitCodeFilled = await runLegalTokenCli(customPlaceholders: filledMap, out: StringBuffer(), err: StringBuffer());
    expect(exitCodeFilled, 0);
  });

  testWidgets(
      'A4 & A6: Cổng đồng ý hiện cho tài khoản thiếu bản ghi/phiên bản thấp, ghi bằng chứng chỉ-thêm đủ trường và không hiện lại sau khi đồng ý',
      (tester) async {
    tester.view.physicalSize = const Size(412, 980);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tokens = TokenStore();
    final api = _FakeLegalApi(tokens); // userTermsVersion = null (tài khoản cũ chưa đồng ý)
    final vault = Vault(iterations: 1000);
    final push = PushService(api);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: _InMemoryCache(vault), push: push);

    // Công tắc tùy chọn mặc định TẮT -> SDK Firebase chưa bao giờ được khởi tạo
    expect(push.consentGranted, false);
    expect(push.isSdkInitialized, false);

    // Sau đăng nhập + sau nhập PIN đúng -> tài khoản cũ rơi vào trạng thái consentGate (chưa vào ready)
    await session.login('cu@example.com', 'matkhau123');
    expect(session.status, SessionStatus.awaitingPin);
    await session.submitLoginPin('246810');
    expect(session.status, SessionStatus.consentGate);

    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: session,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Consumer<Session>(
            builder: (_, s, __) => s.status == SessionStatus.consentGate
                ? const ConsentGateScreen()
                : const Scaffold(body: Center(child: Text('DA_VAO_UNG_DUNG'))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Chưa tích hộp kiểm -> bấm "Đồng ý và tiếp tục" bị chặn
    await tester.ensureVisible(find.byKey(const ValueKey('gate_accept_button')));
    await tester.tap(find.byKey(const ValueKey('gate_accept_button')));
    await tester.pumpAndSettle();
    expect(session.status, SessionStatus.consentGate);
    expect(api.consentLedger, isEmpty);

    // Tích đủ điều khoản + độ tuổi -> hoàn tất cổng đồng ý, ghi sổ chỉ-thêm đủ trường, vào ứng dụng
    await tester.ensureVisible(find.byKey(const ValueKey('gate_terms_checkbox')));
    await tester.tap(find.byKey(const ValueKey('gate_terms_checkbox')));
    await tester.ensureVisible(find.byKey(const ValueKey('gate_age_checkbox')));
    await tester.tap(find.byKey(const ValueKey('gate_age_checkbox')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('gate_accept_button')));
    await tester.tap(find.byKey(const ValueKey('gate_accept_button')));
    await tester.pumpAndSettle();

    expect(session.status, SessionStatus.ready);
    expect(find.text('DA_VAO_UNG_DUNG'), findsOneWidget);
    expect(api.consentLedger.length, 2);
    for (final rec in api.consentLedger) {
      expect(rec['user_id'], 'u_legacy');
      expect(rec['granted'], true);
      expect(rec['legal_version'], LegalConfig.legalVersion);
      expect((rec['doc_sha256'] as String).length, 64);
      expect(rec['app_version'], LegalConfig.appVersion);
      expect(rec['locale'], 'vi');
      expect(rec['source'], 'consent_gate');
      expect(rec.containsKey('ip'), false, reason: 'Không lưu thêm dữ liệu không cần thiết như địa chỉ IP');
    }

    // Đăng xuất rồi đăng nhập lại -> đã có bản ghi phiên bản hiện hành -> KHÔNG hiện lại cổng đồng ý
    await session.logout();
    await session.login('cu@example.com', 'matkhau123');
    await session.submitLoginPin('246810');
    expect(session.status, SessionStatus.ready, reason: 'Không hiện lại cổng đồng ý sau khi đã đồng ý');
  });

  testWidgets(
      'A4-c & A6: Hộp thoại AI bên thứ ba lần đầu (Đồng ý và dùng / Không dùng) và rút lại đồng ý chỉ-thêm trong Cài đặt',
      (tester) async {
    final tokens = TokenStore()..accessToken = _fakeJwt('u_legacy', typ: 'access');
    final api = _FakeLegalApi(tokens);
    final vault = Vault(iterations: 1000);
    final push = PushService(api);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: _InMemoryCache(vault), push: push);
    final appData = AppData(api, _InMemoryCache(vault))
      ..me = {
        'id': 'u_legacy',
        'full_name': 'Lê Thị Cũ',
        'email': 'cu@example.com',
        'phone': '+84912345678',
        'terms_version': LegalConfig.legalVersion,
        'terms_accepted_at': '2026-11-30T08:00:00Z',
      }
      ..settings = {
        'ai_third_party_enabled': false,
        'push_notifications_enabled': false,
      };

    bool? consentResult;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<Session>.value(value: session),
          ChangeNotifierProvider<AppData>.value(value: appData),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Column(children: [
              Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () async {
                    consentResult = await ensureThirdPartyAiConsent(ctx);
                  },
                  child: const Text('Thử Gõ nhanh'),
                ),
              ),
              Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const PrivacyAndDataScreen())),
                  child: const Text('Mở Quyền riêng tư'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );

    // 1. Lần đầu bấm "Thử Gõ nhanh" -> hiện hộp thoại nêu rõ Google LLC, bấm "Không dùng" -> từ chối, không bật AI
    await tester.tap(find.text('Thử Gõ nhanh'));
    await tester.pumpAndSettle();
    expect(find.text('Đồng ý sử dụng AI bên thứ ba?'), findsOneWidget);
    expect(find.textContaining('Google LLC'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ai_consent_decline_btn')));
    await tester.pumpAndSettle();
    expect(consentResult, false);
    expect(appData.settings['ai_third_party_enabled'], false);

    // 2. Bấm lại và chọn "Đồng ý và dùng" -> ghi bằng chứng chỉ-thêm source='ai_prompt' và bật cờ
    await tester.tap(find.text('Thử Gõ nhanh'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ai_consent_accept_btn')));
    await tester.pumpAndSettle();
    expect(consentResult, true);
    expect(appData.settings['ai_third_party_enabled'], true);
    expect(api.consentLedger.last['purpose'], 'third_party_ai');
    expect(api.consentLedger.last['granted'], true);
    expect(api.consentLedger.last['source'], 'ai_prompt');

    // 3. Mở Cài đặt -> Quyền riêng tư và dữ liệu -> tắt công tắc AI để rút lại đồng ý -> thêm dòng mới granted=false, không ghi đè dòng cũ
    await tester.tap(find.text('Mở Quyền riêng tư'));
    await tester.pumpAndSettle();
    expect(push.isSdkInitialized, false, reason: 'Thông báo đẩy đang tắt nên Firebase SDK không khởi tạo');
    await tester.tap(find.byKey(const ValueKey('privacy_ai_switch')));
    await tester.pumpAndSettle();
    expect(appData.settings['ai_third_party_enabled'], false);
    expect(api.consentLedger.length, 2, reason: 'Sổ cái chỉ-thêm giữ cả lần cấp và lần rút lại đồng ý');
    expect(api.consentLedger.last['granted'], false);
    expect(api.consentLedger.last['source'], 'settings');
  });
}
