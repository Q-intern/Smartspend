import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/push.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/account_screens.dart';
import 'package:smartspend/screens/auth_screens.dart';
import 'package:smartspend/state/app_data.dart';
import 'package:smartspend/state/session.dart';

/// API giả cho các luồng tài khoản: ghi lại mọi lời gọi để kiểm tra dữ liệu gửi đi.
class _FakeAccountApi extends ApiClient {
  _FakeAccountApi(super.tokens);

  final calls = <(String, Map<String, dynamic>, String?)>[];
  String email = 'cu@example.com';
  String phone = '+84912345678';
  bool deleted = false;

  Map<String, dynamic> get me => {'id': 'u1', 'full_name': 'Người Thử', 'email': email, 'phone': phone};

  Never _bad(String code, String msg, [int status = 400]) => throw ApiException(status, code, msg);

  @override
  Future<dynamic> postWithBearer(String path, Object? body, String? bearerToken) async {
    final m = Map<String, dynamic>.from((body ?? {}) as Map);
    calls.add((path, m, bearerToken));
    switch (path) {
      case '/auth/password/forgot/request':
        return {'message': 'ok', 'expires_in': 600, 'reset_ticket': 'ticket_pw'};
      case '/auth/password/forgot/confirm':
        if (bearerToken != 'ticket_pw') _bad('reset_session_expired', 'Phiên đặt lại mật khẩu đã hết hạn', 401);
        if (m['code'] != '123456') _bad('invalid_code', 'Mã xác minh không đúng. Còn 4 lần thử.');
        return {'changed': true};
    }
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    final m = Map<String, dynamic>.from((body ?? {}) as Map);
    calls.add((path, m, null));
    switch (path) {
      case '/auth/password/change':
        if (m['current_password'] != 'matkhau123') _bad('invalid_current_password', 'Mật khẩu hiện tại không đúng');
        return {'changed': true, 'other_sessions_revoked': 2};
      case '/account/email/request':
        if (m['password'] != 'matkhau123') _bad('invalid_password', 'Mật khẩu không đúng');
        return {'masked_email': 'm*****@example.com', 'expires_in': 600, 'delivery': 'simulated'};
      case '/account/email/confirm':
        if (m['code'] != '654321') _bad('invalid_code', 'Mã xác minh không đúng. Còn 4 lần thử.');
        email = 'moi@example.com';
        return me;
      case '/account/delete':
        if (m['password'] != 'matkhau123') _bad('invalid_password', 'Mật khẩu không đúng');
        deleted = true;
        return null;
      case '/auth/logout':
        return null;
    }
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> patch(String path, Object body) async {
    final m = Map<String, dynamic>.from(body as Map);
    calls.add((path, m, null));
    if (path == '/account/phone') {
      if (m['password'] != 'matkhau123') _bad('invalid_password', 'Mật khẩu không đúng');
      phone = m['phone'] as String;
      return me;
    }
    return <String, dynamic>{};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TokenStore tokens;
  late _FakeAccountApi api;
  late Session session;
  late AppData data;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    tokens = TokenStore();
    api = _FakeAccountApi(tokens);
    final vault = Vault(iterations: 1000);
    session = Session(tokens: tokens, api: api, vault: vault, cache: SecureCache(vault), push: PushService(api));
    data = AppData(api, SecureCache(vault))..me = api.me;
  });

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(412, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider<AppData>.value(value: data),
        Provider<ApiClient>.value(value: api),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.light), home: home),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Quên mật khẩu: từ màn Đăng nhập, gửi SĐT đã chuẩn hóa, sai mã báo lỗi, xong quay lại điền sẵn',
      (tester) async {
    await pumpApp(tester, const LoginScreen());
    await tester.tap(find.byKey(const ValueKey('login_forgot_password')));
    await tester.pumpAndSettle();
    expect(find.text('Lấy lại mật khẩu'), findsOneWidget);

    // Định danh sai định dạng: báo lỗi ngay trên máy
    await tester.enterText(find.byKey(const ValueKey('forgot_pw_identifier')), '123');
    await tester.tap(find.text('Gửi mã xác minh'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.$1 == '/auth/password/forgot/request'), isEmpty);

    await tester.enterText(find.byKey(const ValueKey('forgot_pw_identifier')), '0912345678');
    await tester.tap(find.text('Gửi mã xác minh'));
    await tester.pumpAndSettle();
    final req = api.calls.lastWhere((c) => c.$1 == '/auth/password/forgot/request');
    expect(req.$2['identifier'], '+84912345678');
    expect(req.$3, isNull, reason: 'API quên mật khẩu không gửi kèm token');
    expect(find.text('Đặt mật khẩu mới'), findsOneWidget);
    expect(find.textContaining('Chế độ mô phỏng'), findsNothing, reason: 'server gửi email thật thì không hiện ghi chú mô phỏng');

    // Nhập lại mật khẩu không khớp: chặn trên máy
    await tester.enterText(find.byKey(const ValueKey('forgot_pw_code')), '000000');
    await tester.enterText(find.byKey(const ValueKey('forgot_pw_new')), 'matkhaumoi456');
    await tester.enterText(find.byKey(const ValueKey('forgot_pw_new2')), 'matkhaumoi999');
    await tester.tap(find.text('Đặt lại mật khẩu'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu nhập lại không khớp'), findsOneWidget);

    // Sai mã: hiện lỗi từ server, vẫn ở bước 2
    await tester.enterText(find.byKey(const ValueKey('forgot_pw_new2')), 'matkhaumoi456');
    await tester.tap(find.text('Đặt lại mật khẩu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Còn 4 lần thử'), findsOneWidget);

    // Đúng mã: quay lại Đăng nhập, điền sẵn định danh, báo đăng nhập bằng mật khẩu mới
    await tester.enterText(find.byKey(const ValueKey('forgot_pw_code')), '123456');
    await tester.tap(find.text('Đặt lại mật khẩu'));
    await tester.pumpAndSettle();
    final confirmCall = api.calls.lastWhere((c) => c.$1 == '/auth/password/forgot/confirm');
    expect(confirmCall.$3, 'ticket_pw');
    expect(confirmCall.$2['new_password'], 'matkhaumoi456');
    expect(find.text('Đăng nhập'), findsWidgets);
    expect(find.textContaining('Đã đặt lại mật khẩu'), findsOneWidget);
    expect(find.text('0912345678'), findsOneWidget);
  });

  testWidgets('Đổi mật khẩu: kiểm tra trên máy, gửi kèm refresh token để giữ phiên, báo số phiên bị đăng xuất',
      (tester) async {
    await tokens.save('access_x', 'r' * 64);
    await pumpApp(tester, Builder(builder: (ctx) {
      return Scaffold(
        body: Center(
          child: ElevatedButton(onPressed: () => openChangePassword(ctx), child: const Text('Mở')),
        ),
      );
    }));
    await tester.tap(find.text('Mở'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('change_pw_current')), 'matkhau123');
    await tester.enterText(find.byKey(const ValueKey('change_pw_new')), 'matkhau123');
    await tester.enterText(find.byKey(const ValueKey('change_pw_new2')), 'matkhau123');
    await tester.tap(find.widgetWithText(FilledButton, 'Đổi mật khẩu'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu mới phải khác mật khẩu hiện tại'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('change_pw_current')), 'saimatkhau1');
    await tester.enterText(find.byKey(const ValueKey('change_pw_new')), 'matkhaumoi456');
    await tester.enterText(find.byKey(const ValueKey('change_pw_new2')), 'matkhaumoi456');
    await tester.tap(find.widgetWithText(FilledButton, 'Đổi mật khẩu'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu hiện tại không đúng'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('change_pw_current')), 'matkhau123');
    await tester.tap(find.widgetWithText(FilledButton, 'Đổi mật khẩu'));
    await tester.pumpAndSettle();
    final call = api.calls.lastWhere((c) => c.$1 == '/auth/password/change');
    expect(call.$2['refresh_token'], 'r' * 64);
    expect(find.textContaining('2 phiên trên thiết bị khác đã bị đăng xuất'), findsOneWidget);
  });

  testWidgets('Tài khoản: đổi email qua mã gửi tới email mới, đổi số điện thoại, cập nhật hồ sơ', (tester) async {
    await pumpApp(tester, const AccountScreen());
    expect(find.text('cu@example.com'), findsOneWidget);

    // Đổi email
    await tester.tap(find.byKey(const ValueKey('account_email')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('change_email_new')), 'cu@example.com');
    await tester.enterText(find.byKey(const ValueKey('change_email_pw')), 'matkhau123');
    await tester.tap(find.text('Gửi mã tới email mới'));
    await tester.pumpAndSettle();
    expect(find.text('Email mới trùng email hiện tại'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('change_email_new')), 'Moi@Example.com');
    await tester.tap(find.text('Gửi mã tới email mới'));
    await tester.pumpAndSettle();
    expect(api.calls.lastWhere((c) => c.$1 == '/account/email/request').$2['new_email'], 'moi@example.com');
    expect(find.textContaining('m*****@example.com'), findsOneWidget);
    expect(find.textContaining('Chế độ mô phỏng'), findsOneWidget, reason: 'server báo delivery = simulated');
    await tester.enterText(find.byKey(const ValueKey('change_email_code')), '111111');
    await tester.tap(find.text('Xác nhận đổi email'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Còn 4 lần thử'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('change_email_code')), '654321');
    await tester.tap(find.text('Xác nhận đổi email'));
    await tester.pumpAndSettle();
    expect(find.text('Tài khoản'), findsOneWidget);
    expect(find.text('moi@example.com'), findsOneWidget);
    expect(data.me!['email'], 'moi@example.com');

    // Đổi số điện thoại
    await tester.tap(find.byKey(const ValueKey('account_phone')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('change_phone_new')), '0381234567');
    await tester.enterText(find.byKey(const ValueKey('change_phone_pw')), 'sai12345');
    await tester.tap(find.text('Lưu số điện thoại'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu không đúng'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('change_phone_pw')), 'matkhau123');
    await tester.tap(find.text('Lưu số điện thoại'));
    await tester.pumpAndSettle();
    expect(api.calls.lastWhere((c) => c.$1 == '/account/phone').$2['phone'], '+84381234567');
    expect(find.text('0381234567'), findsOneWidget);
  });

  testWidgets('Xóa tài khoản: bắt tích xác nhận và nhập mật khẩu, xóa xong đăng xuất và báo cho người dùng',
      (tester) async {
    await tokens.save('access_x', 'r' * 64);
    await pumpApp(tester, const DeleteAccountScreen());

    await tester.enterText(find.byKey(const ValueKey('delete_account_pw')), 'matkhau123');
    await tester.ensureVisible(find.byKey(const ValueKey('delete_account_btn')));
    await tester.tap(find.byKey(const ValueKey('delete_account_btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Vui lòng tích xác nhận'), findsOneWidget);
    expect(api.deleted, false);

    await tester.tap(find.byKey(const ValueKey('delete_account_ack')));
    await tester.enterText(find.byKey(const ValueKey('delete_account_pw')), 'sai12345');
    await tester.ensureVisible(find.byKey(const ValueKey('delete_account_btn')));
    await tester.tap(find.byKey(const ValueKey('delete_account_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Xóa tài khoản').last);
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu không đúng'), findsOneWidget);
    expect(session.status, isNot(SessionStatus.loggedOut));

    await tester.enterText(find.byKey(const ValueKey('delete_account_pw')), 'matkhau123');
    await tester.ensureVisible(find.byKey(const ValueKey('delete_account_btn')));
    await tester.tap(find.byKey(const ValueKey('delete_account_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Xóa tài khoản').last);
    await tester.pumpAndSettle();
    // Dọn dữ liệu trên máy có thao tác tệp thật (bộ nhớ đệm), chờ cho xong.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(api.deleted, true);
    expect(session.status, SessionStatus.loggedOut);
    expect(session.message, contains('đã được xóa'));
    expect(await tokens.readRefresh(), isNull, reason: 'xóa sạch phiên trên máy');
  });
}
