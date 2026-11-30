import 'dart:convert';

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
import 'package:smartspend/screens/lock_screens.dart';
import 'package:smartspend/state/session.dart';

String _fakeJwt(String userId) {
  String b64(Map<String, Object?> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({'sub': userId})}.sig';
}

class _InMemoryCache extends SecureCache {
  _InMemoryCache(super.vault);
  final Map<String, List<int>> data = {};

  @override
  Future<void> putBytes(String key, List<int> bytes) async {
    if (!vault.isUnlocked) return;
    data[key] = await vault.encrypt(bytes);
  }

  @override
  Future<void> wipe() async {
    data.clear();
  }
}

class _FakeAuthApi extends ApiClient {
  _FakeAuthApi(super.tokens);

  final Map<String, String> accounts = {
    'quy@example.com': 'user_a',
    'lan@example.com': 'user_b',
  };

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    if (path == '/auth/login') {
      final m = Map<String, dynamic>.from(body as Map);
      final id = m['identifier'] as String;
      final uid = accounts[id];
      if (uid == null) throw ApiException(401, 'invalid_credentials', 'Sai thông tin đăng nhập');
      return {
        'user': {'id': uid, 'full_name': 'Người dùng $uid', 'email': id},
        'access_token': _fakeJwt(uid),
        'refresh_token': 'rt_$uid',
      };
    }
    if (path == '/auth/register') {
      final m = Map<String, dynamic>.from(body as Map);
      const uid = 'user_new';
      return {
        'user': {'id': uid, 'full_name': m['full_name'], 'email': m['email'], 'phone': m['phone']},
        'access_token': _fakeJwt(uid),
        'refresh_token': 'rt_$uid',
      };
    }
    return <String, dynamic>{};
  }

  @override
  Future<bool> refresh() async {
    final rt = await tokens.readRefresh();
    if (rt == null || !rt.startsWith('rt_')) return false;
    final uid = rt.substring(3);
    await tokens.save(_fakeJwt(uid), rt, userId: uid);
    return true;
  }
}

Future<void> _enterDigits(WidgetTester tester, String digits) async {
  for (final ch in digits.split('')) {
    await tester.tap(find.text(ch));
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('Cấu hình PBKDF2 mặc định đủ 60.000 vòng băm trên thiết bị di động', () {
    expect(Vault.kdfIterations, 60000);
    expect(extractJwtUserId(_fakeJwt('user_123')), 'user_123');
  });

  test(
      'Luồng phiên PIN: tài khoản mới tạo PIN 1 lần; đăng xuất giữ PIN; đăng nhập lại bằng mật khẩu 0 lần hỏi PIN; tài khoản B không dùng nhầm PIN của A',
      () async {
    final tokens = TokenStore();
    final api = _FakeAuthApi(tokens);
    final vault = Vault(iterations: 1500);
    final cache = _InMemoryCache(vault);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: cache, push: PushService(api));

    // 1. Tài khoản A mới đăng nhập lần đầu trên máy -> chưa có PIN -> vào setupLock đúng 1 lần
    await session.login('quy@example.com', 'matkhau123');
    expect(session.status, SessionStatus.setupLock);
    expect(await vault.hasPin(), false);

    // Kiểm chứng PIN không bao giờ lưu thuần văn bản trong bộ nhớ bảo mật
    await session.completeLockSetup('246810', biometric: false);
    expect(session.status, SessionStatus.ready);
    expect(await vault.hasPin(), true);
    expect(vault.isUnlocked, true);
    final rawStored = await TokenStore.storage.readAll();
    expect(rawStored.values.any((v) => v.contains('246810')), false, reason: 'Không lưu PIN thuần văn bản');
    expect(rawStored.keys.any((k) => k.startsWith('u:user_a:')), true, reason: 'Gắn khóa theo ID tài khoản A');

    // 2. Đăng xuất bình thường: giữ nguyên PIN của A
    await session.logout();
    expect(session.status, SessionStatus.loggedOut);
    expect(vault.isUnlocked, false);

    // 3. Tài khoản A đăng nhập lại bằng mật khẩu -> 0 lần vào màn tạo/nhập PIN, vào thẳng ready!
    var setupCountOnRelogin = 0;
    void listener() {
      if (session.status == SessionStatus.setupLock || session.status == SessionStatus.locked) {
        setupCountOnRelogin++;
      }
    }

    session.addListener(listener);
    await session.login('quy@example.com', 'matkhau123');
    session.removeListener(listener);
    expect(setupCountOnRelogin, 0, reason: 'Tài khoản đã có PIN đăng nhập mật khẩu không hỏi lại PIN');
    expect(session.status, SessionStatus.ready);
    expect(vault.isUnlocked, true, reason: 'Kho dữ liệu đệm sẵn sàng ngay sau xác thực mật khẩu');

    // 4. Khóa ứng dụng / mở lại app không đăng nhập lại -> chỉ hỏi PIN 1 lần (locked, không bao giờ setupLock)
    expect(await session.lockNow(), true);
    expect(session.status, SessionStatus.locked);

    // Nhập sai PIN -> trả về số lượt còn lại, giữ ở locked, KHÔNG nhảy sang setupLock
    final left = await session.unlockWithPin('999999');
    expect(left, 4);
    expect(session.status, SessionStatus.locked);

    // Nhập đúng PIN của A -> mở khóa vào ready
    expect(await session.unlockWithPin('246810'), isNull);
    expect(session.status, SessionStatus.ready);

    // Giả lập đóng hẳn app và mở lại (Session.init)
    final vaultRestart = Vault(iterations: 1500);
    final tokensRestart = TokenStore();
    final apiRestart = _FakeAuthApi(tokensRestart);
    final sessionRestart = Session(
      tokens: tokensRestart,
      api: apiRestart,
      vault: vaultRestart,
      cache: _InMemoryCache(vaultRestart),
      push: PushService(apiRestart),
    );
    await sessionRestart.init();
    expect(sessionRestart.status, SessionStatus.locked, reason: 'Mở lại app vào màn nhập PIN 1 lần, không tạo lại PIN');
    expect(await sessionRestart.unlockWithPin('246810'), isNull);
    expect(sessionRestart.status, SessionStatus.ready);

    // 5. Tài khoản B đăng nhập trên cùng thiết bị sau khi A đăng xuất -> KHÔNG dùng PIN của A
    await sessionRestart.logout();
    await sessionRestart.login('lan@example.com', 'matkhau123');
    expect(sessionRestart.status, SessionStatus.setupLock, reason: 'Tài khoản B chưa có PIN phải tạo PIN riêng');
    expect(await vaultRestart.hasPin(), false);
    expect(await vaultRestart.unlockWithPin('246810'), false, reason: 'PIN của A không mở được cho B');

    await sessionRestart.completeLockSetup('135790', biometric: false);
    expect(sessionRestart.status, SessionStatus.ready);

    // Đổi ngược về tài khoản A -> PIN cũ 246810 của A vẫn còn nguyên, 0 lần bắt tạo lại
    await sessionRestart.logout();
    await sessionRestart.login('quy@example.com', 'matkhau123');
    expect(sessionRestart.status, SessionStatus.ready);
    await sessionRestart.lockNow();
    expect(await sessionRestart.unlockWithPin('135790'), isNotNull, reason: 'PIN của B không mở được A');
    expect(await sessionRestart.unlockWithPin('246810'), isNull, reason: 'PIN gốc của A vẫn nguyên vẹn');
  });

  test('Tự động di chuyển khóa PIN phiên bản cũ (chưa gắn userId) sang tài khoản hiện tại mà không mất PIN', () async {
    // Tạo dữ liệu theo định dạng cũ (chưa gọi bindUser -> khóa lưu ở pin_salt, wrapped_key...)
    final legacyVault = Vault(iterations: 1500);
    await legacyVault.setPin('369258');
    expect((await TokenStore.storage.readAll()).containsKey('wrapped_key'), true);

    // Nâng cấp lên bản mới: bindUser('user_legacy') tự chuyển sang u:user_legacy:*
    final upgradedVault = Vault(iterations: 1500);
    await upgradedVault.bindUser('user_legacy');
    final allAfter = await TokenStore.storage.readAll();
    expect(allAfter.containsKey('wrapped_key'), false, reason: 'Đã dọn khóa chung cũ');
    expect(allAfter.containsKey('u:user_legacy:wrapped_key'), true, reason: 'Đã chuyển sang khóa riêng của user_legacy');
    expect(await upgradedVault.hasPin(), true);
    expect(await upgradedVault.unlockWithPin('369258'), true, reason: 'Người dùng cũ giữ nguyên mã PIN');
  });

  testWidgets(
      'Giao diện SetupLockScreen & LockScreen: nhập xác nhận lệch quay về bước 1 không thoát luồng; nhập sai PIN chỉ xóa ô báo lỗi; Quên PIN đặt lại được mã mới',
      (tester) async {
    tester.view.physicalSize = const Size(412, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tokens = TokenStore();
    final api = _FakeAuthApi(tokens);
    final vault = Vault(iterations: 1500);
    final session = Session(
      tokens: tokens,
      api: api,
      vault: vault,
      cache: _InMemoryCache(vault),
      push: PushService(api),
    );

    await session.login('quy@example.com', 'matkhau123');
    expect(session.status, SessionStatus.setupLock);

    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: session,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Consumer<Session>(
            builder: (_, s, __) => switch (s.status) {
              SessionStatus.setupLock => const SetupLockScreen(),
              SessionStatus.locked => const LockScreen(),
              SessionStatus.ready => const Scaffold(body: Center(child: Text('MAN_CHINH'))),
              _ => const Scaffold(body: Center(child: Text('DANG_XUAT'))),
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Bước 1 tạo PIN: nhập mã dễ đoán 123456 -> báo lỗi dễ đoán, giữ nguyên bước 1
    expect(find.text('Tạo mã PIN 6 số'), findsOneWidget);
    await _enterDigits(tester, '123456');
    expect(find.text('Mã PIN quá dễ đoán, hãy chọn mã khác'), findsOneWidget);
    expect(find.text('Tạo mã PIN 6 số'), findsOneWidget);

    // Nhập mã hợp lệ lần 1 (246810) -> sang bước xác nhận "Nhập lại mã PIN"
    await _enterDigits(tester, '246810');
    expect(find.text('Nhập lại mã PIN'), findsOneWidget);

    // Nhập lần 2 không khớp (246819) -> báo lỗi không khớp, quay về bước 1 "Tạo mã PIN 6 số", KHÔNG thoát luồng
    await _enterDigits(tester, '246819');
    expect(find.text('Hai lần nhập mã PIN không khớp, hãy nhập lại'), findsOneWidget);
    expect(find.text('Tạo mã PIN 6 số'), findsOneWidget);
    expect(session.status, SessionStatus.setupLock);

    // Nhập khớp 2 lần -> lưu thành công và vào màn chính
    await _enterDigits(tester, '246810');
    expect(find.text('Nhập lại mã PIN'), findsOneWidget);
    await _enterDigits(tester, '246810');
    expect(find.text('MAN_CHINH'), findsOneWidget);

    // Khóa màn hình -> hiện LockScreen (chỉ nhập 1 lần)
    await session.lockNow();
    await tester.pumpAndSettle();
    expect(find.text('Nhập mã PIN'), findsOneWidget);

    // Nhập sai PIN -> báo lỗi còn 4 lần thử, xóa ô, vẫn ở LockScreen (không sang SetupLockScreen)
    await _enterDigits(tester, '999999');
    expect(find.text('Sai mã PIN. Còn 4 lần thử.'), findsOneWidget);
    expect(find.text('Nhập mã PIN'), findsOneWidget);
    expect(find.text('Tạo mã PIN 6 số'), findsNothing);

    // Bấm "Quên PIN? Đăng nhập lại" -> đăng xuất kèm xóa PIN của tài khoản hiện tại để đặt lại PIN mới sau khi xác thực mật khẩu
    await tester.tap(find.text('Quên PIN? Đăng nhập lại'));
    await tester.pumpAndSettle();
    expect(find.text('DANG_XUAT'), findsOneWidget);

    await session.login('quy@example.com', 'matkhau123');
    await tester.pumpAndSettle();
    expect(find.text('Tạo mã PIN 6 số'), findsOneWidget, reason: 'Quên PIN cho phép đặt lại PIN mới sau khi đăng nhập mật khẩu');
  });
}
