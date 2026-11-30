import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/push.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/auth_screens.dart';
import 'package:smartspend/state/session.dart';

class _FakeRegisterApi extends ApiClient {
  _FakeRegisterApi() : super(TokenStore());

  final Set<String> takenEmails = {'da_co@example.com'};
  final Set<String> takenPhones = {'+84909999999'};
  Map<String, dynamic>? lastPayload;

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    if (path == '/auth/register') {
      final m = Map<String, dynamic>.from(body as Map);
      final email = (m['email'] as String).toLowerCase();
      final phone = m['phone'] as String;
      if (takenEmails.contains(email)) {
        throw ApiException(409, 'email_taken', 'Email đã được sử dụng');
      }
      if (takenPhones.contains(phone)) {
        throw ApiException(409, 'phone_taken', 'Số điện thoại đã được sử dụng');
      }
      lastPayload = m;
      return {
        'status': 'pin_setup_required',
        'pin_status': 'setup_required',
        'pin_ticket': 'pt_u_new',
        'pin_ticket_expires_in': 300,
        'user': {
          'id': 'u_new',
          'full_name': m['full_name'],
          'email': email,
          'phone': phone,
          'has_pin': false,
          'terms_version': m['terms_version'],
          'terms_accepted_at': '2026-11-30T10:00:00Z',
          'age_verified_at': '2026-11-30T10:00:00Z',
        },
      };
    }
    return <String, dynamic>{};
  }
}

class _FakeTokenStore extends TokenStore {
  String? savedRefresh;
  String? savedUserId;
  @override
  Future<void> save(String access, String refresh, {String? userId}) async {
    accessToken = access;
    savedRefresh = refresh;
    savedUserId = userId;
  }
}

void _tapRichSpan(WidgetTester tester, String spanText) {
  final richFinder = find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText().contains(spanText),
  );
  final element = tester.element(richFinder.first);
  final renderParagraph = element.renderObject as RenderParagraph;
  renderParagraph.text.visitChildren((span) {
    if (span is TextSpan && span.text == spanText && span.recognizer is TapGestureRecognizer) {
      (span.recognizer as TapGestureRecognizer).onTap!();
      return false;
    }
    return true;
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('Chuẩn hóa và hiển thị số điện thoại di động Việt Nam', () {
    expect(normalizeVnPhone('0912345678'), '+84912345678');
    expect(normalizeVnPhone('+84912345678'), '+84912345678');
    expect(normalizeVnPhone(' 038 123 4567 '), '+84381234567');
    expect(normalizeVnPhone('091234567'), isNull, reason: '9 số thiếu');
    expect(normalizeVnPhone('09123456789'), isNull, reason: '11 số thừa');
    expect(normalizeVnPhone('+840912345678'), isNull, reason: '+84 không đi kèm số 0');
    expect(normalizeVnPhone('0241234567'), isNull, reason: 'số cố định không phải di động');
    expect(formatLocalVnPhone('+84912345678'), '0912345678');
  });

  testWidgets(
      'Form đăng ký: kiểm tra định dạng Email/SĐT, bắt buộc tích điều khoản, mở trang điều khoản không mất dữ liệu, báo trùng đúng ô và lưu chuẩn hóa',
      (tester) async {
    tester.view.physicalSize = const Size(412, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tokens = _FakeTokenStore();
    final api = _FakeRegisterApi();
    final vault = Vault();
    final session = Session(tokens: tokens, api: api, vault: vault, cache: SecureCache(vault), push: PushService(api));

    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: session,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const RegisterScreen())),
                child: const Text('Đi tới đăng ký'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Đi tới đăng ký'));
    await tester.pumpAndSettle();

    // 1. Hộp kiểm mặc định KHÔNG tích sẵn
    final cb = tester.widget<Checkbox>(find.byKey(const ValueKey('register_consent_checkbox')));
    expect(cb.value, false);

    // 2. Điền dữ liệu nhưng chưa tích đồng ý -> báo đỏ "Bạn cần đồng ý để tiếp tục" và không gửi API
    await tester.enterText(find.widgetWithText(TextFormField, 'Họ tên'), 'Nguyễn Văn Quý');
    await tester.enterText(find.byKey(const ValueKey('register_email_field')), '  QUY@Example.com  ');
    await tester.enterText(find.byKey(const ValueKey('register_phone_field')), '0912345678');
    await tester.enterText(find.byKey(const ValueKey('register_pw_field')), 'matkhau123');
    await tester.enterText(find.byKey(const ValueKey('register_pw2_field')), 'matkhau123');
    await tester.tap(find.text('Đăng ký'));
    await tester.pumpAndSettle();

    expect(find.text('Bạn cần đồng ý để tiếp tục'), findsOneWidget);
    expect(api.lastPayload, isNull);

    // 3. Bấm liên kết "Điều khoản sử dụng" và "Chính sách chia sẻ dữ liệu": mở màn hình giữ chỗ, quay lại giữ nguyên dữ liệu đã nhập
    _tapRichSpan(tester, 'Điều khoản sử dụng');
    await tester.pumpAndSettle();
    expect(find.text('Nội dung sẽ được cập nhật'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Nguyễn Văn Quý'), findsOneWidget, reason: 'Không làm mất dữ liệu đã nhập');

    _tapRichSpan(tester, 'Chính sách chia sẻ dữ liệu');
    await tester.pumpAndSettle();
    expect(find.text('Nội dung sẽ được cập nhật'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 4. Kiểm tra báo lỗi trùng đúng ô (SĐT trùng)
    await tester.tap(find.byKey(const ValueKey('register_consent_checkbox')));
    await tester.enterText(find.byKey(const ValueKey('register_phone_field')), '0909999999');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đăng ký'));
    await tester.pumpAndSettle();
    expect(find.text('Số điện thoại đã được sử dụng'), findsOneWidget);
    expect(api.lastPayload, isNull);

    // 5. Nhập SĐT hợp lệ chưa trùng -> lưu chuẩn hóa email thường, SĐT +84..., cờ và phiên bản điều khoản
    await tester.enterText(find.byKey(const ValueKey('register_phone_field')), '0912345678');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đăng ký'));
    await tester.pumpAndSettle();

    expect(api.lastPayload, isNotNull);
    expect(api.lastPayload!['email'], 'quy@example.com');
    expect(api.lastPayload!['phone'], '+84912345678');
    expect(api.lastPayload!['terms_accepted'], true);
    expect(api.lastPayload!['terms_version'], kCurrentTermsVersion);
  });
}
