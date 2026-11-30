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

String _fakeJwt(String userId, {String typ = 'access'}) {
  String b64(Map<String, Object?> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': typ})}.${b64({'sub': userId, 'typ': typ})}.sig';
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

class _ServerUserRecord {
  final String id;
  final String email;
  String password;
  String? pin; // mô phỏng cột pin_hash trên máy chủ
  int pinFailedCount = 0;
  DateTime? pinLockedUntil;
  bool pinResetRequired = false;
  String termsVersion = '2026-11-30';

  _ServerUserRecord({
    required this.id,
    required this.email,
    this.password = 'matkhau123',
    this.pin,
  });
}

/// Máy chủ giả lập đầy đủ hành vi B1–B5 (băm PIN gắn tài khoản trên server, khóa lũy tiến bền vững, quên PIN qua OTP email).
class _FakePinServerApi extends ApiClient {
  _FakePinServerApi(super.tokens);

  DateTime now = DateTime(2026, 11, 30, 10, 0);
  final Map<String, _ServerUserRecord> usersByEmail = {
    'quy@example.com': _ServerUserRecord(id: 'user_a', email: 'quy@example.com', pin: '246810'),
    'lan@example.com': _ServerUserRecord(id: 'user_b', email: 'lan@example.com', pin: '135790'),
    'legacy_local@example.com': _ServerUserRecord(id: 'user_legacy', email: 'legacy_local@example.com', pin: null),
  };

  String? lastSentEmailOtp;
  String? _activeForgotUserId;
  int dataCallsCount = 0;

  _ServerUserRecord? _byId(String uid) =>
      usersByEmail.values.where((u) => u.id == uid).firstOrNull;

  int _lockDuration(int fails) {
    if (fails < 5) return 0;
    return switch (fails) {
      5 => 30,
      6 => 60,
      7 => 300,
      8 => 900,
      9 => 3600,
      _ => -1,
    };
  }

  int _lockedRemaining(_ServerUserRecord u) {
    final until = u.pinLockedUntil;
    if (until == null || !until.isAfter(now)) return 0;
    return until.difference(now).inSeconds;
  }

  Map<String, dynamic> _userJson(_ServerUserRecord u) => {
        'id': u.id,
        'full_name': 'Người dùng ${u.id}',
        'email': u.email,
        'has_pin': u.pin != null,
        'terms_version': u.termsVersion,
        'terms_accepted_at': '2026-11-30T08:00:00Z',
        'age_verified_at': '2026-11-30T08:00:00Z',
      };

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    final t = tokens.accessToken;
    if (t == null || !t.contains(base64Url.encode(utf8.encode('"typ":"access"')).substring(0, 6))) {
      // Kiểm tra payload JWT chỉ cho phép typ == access
    }
    final parts = (t ?? '').split('.');
    if (parts.length != 3) throw ApiException(401, 'unauthorized', 'Chưa đăng nhập');
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
    if (payload['typ'] != 'access') {
      throw ApiException(403, 'pin_required', 'Chưa xác thực mã PIN');
    }
    dataCallsCount++;
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<dynamic> post(String path, [Object? body]) =>
      postWithBearer(path, body, tokens.accessToken);

  @override
  Future<dynamic> postWithBearer(String path, Object? body, String? bearerToken) async {
    final m = body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};

    if (path == '/auth/register') {
      final email = (m['email'] as String).toLowerCase();
      final u = _ServerUserRecord(id: 'user_reg_${usersByEmail.length + 1}', email: email, password: m['password'] as String);
      usersByEmail[email] = u;
      return {
        'status': 'pin_setup_required',
        'pin_status': 'setup_required',
        'pin_ticket': _fakeJwt(u.id, typ: 'pin_pending'),
        'pin_ticket_expires_in': 300,
        'user': _userJson(u),
      };
    }

    if (path == '/auth/login') {
      final id = (m['identifier'] as String).toLowerCase();
      final pw = m['password'] as String;
      final u = usersByEmail[id];
      if (u == null || u.password != pw) {
        throw ApiException(401, 'invalid_credentials', 'Email hoặc mật khẩu không đúng');
      }
      return {
        'status': u.pin != null ? 'pin_required' : 'pin_setup_required',
        'pin_status': u.pin != null ? 'required' : 'setup_required',
        'pin_ticket': _fakeJwt(u.id, typ: 'pin_pending'),
        'pin_ticket_expires_in': 300,
        'pin_reset_required': u.pinResetRequired,
        'pin_locked_seconds': _lockedRemaining(u),
        'pin_failed_count': u.pinFailedCount,
        'user': _userJson(u),
      };
    }

    if (path == '/auth/logout') {
      return <String, dynamic>{};
    }

    if (path == '/auth/pin/setup') {
      final uid = extractJwtUserId(bearerToken);
      final u = uid == null ? null : _byId(uid);
      if (u == null) throw ApiException(401, 'pin_session_expired', 'Phiên chờ hết hạn');
      if (u.pin != null) throw ApiException(409, 'pin_already_set', 'Tài khoản đã có mã PIN');
      u.pin = m['pin'] as String;
      u.pinFailedCount = 0;
      u.pinLockedUntil = null;
      u.pinResetRequired = false;
      return {
        'user': _userJson(u),
        'access_token': _fakeJwt(u.id, typ: 'access'),
        'refresh_token': 'rt_${u.id}_${now.millisecondsSinceEpoch}',
        'expires_in': 1200,
      };
    }

    if (path == '/auth/pin/verify') {
      final uid = extractJwtUserId(bearerToken);
      final u = uid == null ? null : _byId(uid);
      if (u == null) throw ApiException(401, 'pin_session_expired', 'Phiên hết hạn');
      if (u.pinResetRequired) {
        throw ApiException(423, 'pin_reset_required', 'Đã sai PIN 10 lần, buộc Quên mã PIN.', {
          'pin_reset_required': true,
          'remaining_until_reset': 0,
        });
      }
      final lockRem = _lockedRemaining(u);
      if (lockRem > 0) {
        throw ApiException(429, 'pin_locked', 'Đang tạm khóa $lockRem giây', {
          'retry_after_seconds': lockRem,
          'failed_count': u.pinFailedCount,
          'remaining_until_reset': 10 - u.pinFailedCount,
        });
      }
      final rawPin = m['pin'] as String;
      if (rawPin != u.pin) {
        u.pinFailedCount += 1;
        final dur = _lockDuration(u.pinFailedCount);
        if (dur < 0) {
          u.pinResetRequired = true;
          u.pinLockedUntil = null;
          throw ApiException(423, 'pin_reset_required', 'Đã nhập sai mã PIN 10 lần. Vui lòng chọn "Quên mã PIN?".', {
            'pin_reset_required': true,
            'failed_count': u.pinFailedCount,
            'remaining_until_reset': 0,
          });
        }
        if (dur > 0) {
          u.pinLockedUntil = now.add(Duration(seconds: dur));
          throw ApiException(429, 'pin_locked', 'Tạm khóa $dur giây', {
            'retry_after_seconds': dur,
            'failed_count': u.pinFailedCount,
            'remaining_until_reset': 10 - u.pinFailedCount,
          });
        }
        throw ApiException(401, 'invalid_pin', 'Mã PIN không đúng. Còn ${5 - u.pinFailedCount} lần thử trước khi tạm khóa.', {
          'failed_count': u.pinFailedCount,
          'remaining_before_lock': 5 - u.pinFailedCount,
          'remaining_until_reset': 10 - u.pinFailedCount,
        });
      }
      u.pinFailedCount = 0;
      u.pinLockedUntil = null;
      u.pinResetRequired = false;
      return {
        'user': _userJson(u),
        'access_token': _fakeJwt(u.id, typ: 'access'),
        'refresh_token': 'rt_${u.id}_${now.millisecondsSinceEpoch}',
        'expires_in': 1200,
      };
    }

    if (path == '/auth/pin/forgot/request') {
      String? uid = extractJwtUserId(bearerToken);
      if (uid == null) {
        final id = (m['identifier'] as String? ?? '').toLowerCase();
        final pw = m['password'] as String? ?? '';
        final u = usersByEmail[id];
        if (u == null || u.password != pw) {
          throw ApiException(401, 'invalid_credentials', 'Email hoặc mật khẩu không đúng');
        }
        uid = u.id;
      }
      final u = _byId(uid)!;
      _activeForgotUserId = u.id;
      lastSentEmailOtp = '654321';
      return {
        'masked_email': 'q**y@example.com',
        'expires_in': 600,
        'delivery': 'simulated',
        'forgot_ticket': _fakeJwt(u.id, typ: 'pin_pending'),
      };
    }

    if (path == '/auth/pin/forgot/verify') {
      if ((m['code'] as String?) != lastSentEmailOtp || _activeForgotUserId == null) {
        throw ApiException(400, 'invalid_reset_code', 'Mã xác minh không đúng');
      }
      return {
        'reset_token': 'rst_${_activeForgotUserId!}',
        'expires_in': 300,
      };
    }

    if (path == '/auth/pin/forgot/confirm') {
      final tok = bearerToken ?? '';
      if (!tok.startsWith('rst_')) throw ApiException(400, 'invalid_reset_token', 'Token đặt lại không hợp lệ');
      final uid = tok.substring(4);
      final u = _byId(uid)!;
      u.pin = m['new_pin'] as String;
      u.pinFailedCount = 0;
      u.pinLockedUntil = null;
      u.pinResetRequired = false;
      _activeForgotUserId = null;
      return {
        'user': _userJson(u),
        'access_token': _fakeJwt(u.id, typ: 'access'),
        'refresh_token': 'rt_${u.id}_${now.millisecondsSinceEpoch}',
        'expires_in': 1200,
      };
    }

    return <String, dynamic>{};
  }

  @override
  Future<bool> refresh() async {
    final rt = await tokens.readRefresh();
    if (rt == null || !rt.startsWith('rt_')) return false;
    final parts = rt.split('_');
    final uid = '${parts[1]}_${parts[2]}';
    final u = _byId(uid);
    if (u == null || u.pinResetRequired) {
      refreshRejected = true;
      return false;
    }
    await tokens.save(_fakeJwt(uid, typ: 'access'), rt, userId: uid);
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

  test('B1 & B2: Đúng mật khẩu nhưng chưa nhập PIN -> không vào được (kể cả tắt/mở app, Back, deep link, thông báo đẩy, quá 5 phút)',
      () async {
    final tokens = TokenStore();
    final api = _FakePinServerApi(tokens);
    final vault = Vault(iterations: 1200);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: _InMemoryCache(vault), push: PushService(api));

    // 1. Đăng nhập bước 1 (đúng mật khẩu) -> vào awaitingPin, CHƯA có access_token hay refresh_token
    await session.login('quy@example.com', 'matkhau123');
    expect(session.status, SessionStatus.awaitingPin);
    expect(session.pendingMode, PinPendingMode.verify);
    expect(tokens.accessToken, isNull);
    expect(await tokens.readRefresh(), isNull);
    expect(await tokens.hasVerifiedPinForSession(), false);
    expect(session.canUseBiometricUnlock, false, reason: 'Sinh trắc học không thay PIN ở bước đăng nhập');
    expect(await session.unlockWithBiometric(), false);

    // 2. Mở bằng thông báo đẩy hoặc deep link khi đang chờ PIN -> KHÔNG chuyển sang ready
    session.openLink({'budget_id': 'b_123'});
    expect(session.status, SessionStatus.awaitingPin);
    expect(api.dataCallsCount, 0);

    // 3. Tắt app rồi mở lại trong vòng 5 phút -> vẫn rơi vào màn chờ PIN, không bao giờ vào thẳng app
    final tokensReopen = TokenStore();
    final apiReopen = _FakePinServerApi(tokensReopen);
    final vaultReopen = Vault(iterations: 1200);
    final sessionReopen = Session(
      tokens: tokensReopen,
      api: apiReopen,
      vault: vaultReopen,
      cache: _InMemoryCache(vaultReopen),
      push: PushService(apiReopen),
    );
    await sessionReopen.init();
    expect(sessionReopen.status, SessionStatus.awaitingPin);
    expect(sessionReopen.pendingMode, PinPendingMode.verify);

    // 4. Bấm Back (cancelPendingPin) -> hủy phiên chờ, về loggedOut
    await sessionReopen.cancelPendingPin();
    expect(sessionReopen.status, SessionStatus.loggedOut);
    expect(await tokensReopen.readPendingPin(), isNull);

    // 5. Bỏ màn PIN quá 5 phút -> tự hủy phiên chờ
    await session.login('quy@example.com', 'matkhau123');
    session.pendingExpiresAt = DateTime.now().subtract(const Duration(seconds: 1));
    expect(await session.expirePendingIfNeeded(), true);
    expect(session.status, SessionStatus.loggedOut);
  });

  test(
      'B1, B3 & B7: Tài khoản mới tạo PIN 1 lần (thoát dở lần sau buộc tạo lại); đăng xuất/đăng nhập lại & thiết bị mới: 0 lần tạo PIN, đúng 1 lần nhập PIN; tài khoản B không dùng PIN của A',
      () async {
    final tokens = TokenStore();
    final api = _FakePinServerApi(tokens);
    final vault = Vault(iterations: 1200);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: _InMemoryCache(vault), push: PushService(api));

    // 1. Đăng ký tài khoản mới -> awaitingPin(setup)
    await session.register('Nguyễn Văn Mới', 'moi@example.com', '0912345678', 'matkhau123', termsAccepted: true);
    expect(session.status, SessionStatus.awaitingPin);
    expect(session.pendingMode, PinPendingMode.setup);

    // Thoát giữa chừng chưa tạo PIN -> lần đăng nhập sau vẫn bị buộc tạo PIN
    await session.cancelPendingPin();
    await session.login('moi@example.com', 'matkhau123');
    expect(session.status, SessionStatus.awaitingPin);
    expect(session.pendingMode, PinPendingMode.setup);

    // Tạo PIN đúng 1 lần -> vào thẳng ready và đặt mốc vừa mở khóa (không hỏi lần 2 ngay lập tức)
    await session.completeLockSetup('258036', biometric: false);
    expect(session.status, SessionStatus.ready);
    expect(await tokens.hasVerifiedPinForSession(), true);
    expect(await session.lockNow(), false, reason: 'Mốc vừa mở khóa ngăn hỏi PIN lần 2 ngay sau đăng nhập');

    // 2. Đăng xuất rồi đăng nhập lại -> 0 lần tạo PIN, đúng 1 lần nhập PIN
    await session.logout();
    expect(session.status, SessionStatus.loggedOut);

    var sawSetupMode = false;
    session.addListener(() {
      if (session.status == SessionStatus.awaitingPin && session.pendingMode == PinPendingMode.setup) {
        sawSetupMode = true;
      }
    });
    await session.login('moi@example.com', 'matkhau123');
    expect(sawSetupMode, false, reason: '0 lần vào luồng tạo PIN');
    expect(session.status, SessionStatus.awaitingPin);
    expect(session.pendingMode, PinPendingMode.verify);

    // Nhập PIN sai không vào được
    final wrong = await session.submitLoginPin('999999');
    expect(wrong.ok, false);
    expect(session.status, SessionStatus.awaitingPin);

    // Nhập PIN đúng -> vào ready
    final right = await session.submitLoginPin('258036');
    expect(right.ok, true);
    expect(session.status, SessionStatus.ready);

    // 3. Thiết bị mới hoàn toàn (xóa sạch dữ liệu cục bộ app) -> nhờ PIN gắn tài khoản trên máy chủ (B3), vẫn nhận ra đã có PIN!
    FlutterSecureStorage.setMockInitialValues({});
    final newDeviceTokens = TokenStore();
    final newDeviceVault = Vault(iterations: 1200);
    final newDeviceSession = Session(
      tokens: newDeviceTokens,
      api: api..tokens.accessToken = null,
      vault: newDeviceVault,
      cache: _InMemoryCache(newDeviceVault),
      push: PushService(api),
    );
    await newDeviceSession.login('moi@example.com', 'matkhau123');
    expect(newDeviceSession.status, SessionStatus.awaitingPin);
    expect(newDeviceSession.pendingMode, PinPendingMode.verify, reason: 'Thiết bị mới không bắt tạo lại PIN');
    expect((await newDeviceSession.submitLoginPin('258036')).ok, true);
    expect(newDeviceSession.status, SessionStatus.ready);

    // 4. Tài khoản B không dùng được PIN của tài khoản A
    await newDeviceSession.logout();
    await newDeviceSession.login('lan@example.com', 'matkhau123');
    expect((await newDeviceSession.submitLoginPin('258036')).ok, false, reason: 'PIN của A bị từ chối trên tài khoản B');
    expect(newDeviceSession.status, SessionStatus.awaitingPin);
    expect((await newDeviceSession.submitLoginPin('135790')).ok, true);
    expect(newDeviceSession.status, SessionStatus.ready);
  });

  test('B3 & B7: Tài khoản cũ mới chỉ có PIN cục bộ tự đồng bộ âm thầm lên máy chủ; xóa cờ phiên bị hỏi lại PIN', () async {
    final tokens = TokenStore();
    final api = _FakePinServerApi(tokens);
    final vault = Vault(iterations: 1200);

    // Giả lập máy của người dùng cũ đã có PIN cục bộ '369258' nhưng trên server pin_hash đang null
    await vault.bindUser('user_legacy');
    await vault.setPin('369258');

    final session = Session(tokens: tokens, api: api, vault: vault, cache: _InMemoryCache(vault), push: PushService(api));
    await session.login('legacy_local@example.com', 'matkhau123');
    expect(session.status, SessionStatus.awaitingPin);
    expect(session.pendingMode, PinPendingMode.syncLocal, reason: 'Hiện màn nhập PIN 1 lần, không bắt tạo lại');

    final syncRes = await session.submitLoginPin('369258');
    expect(syncRes.ok, true);
    expect(session.status, SessionStatus.ready);
    expect(api.usersByEmail['legacy_local@example.com']!.pin, '369258', reason: 'Đã đồng bộ băm PIN lên máy chủ');

    // Kể cả khi người dùng tắt khóa nhanh lúc mở lại app (disableLock), nếu cờ session_pin_verified bị xóa -> BẮT BUỘC hỏi lại PIN!
    await vault.disableLock();
    await tokens.clearPinVerifiedFlag();

    final restarted = Session(
      tokens: tokens,
      api: api,
      vault: Vault(iterations: 1200),
      cache: _InMemoryCache(vault),
      push: PushService(api),
    );
    await restarted.init();
    expect(restarted.status, SessionStatus.locked, reason: 'Xóa cờ phiên thì không được bỏ qua màn PIN');
    expect(restarted.canUseBiometricUnlock, false, reason: 'Mất cờ phiên phải nhập lại PIN thật');
  });

  testWidgets(
      'B4, B5 & B7: Khóa lũy tiến sau 5 lần sai giữ nguyên khi mở lại app; sai 10 lần hủy phiên buộc Quên PIN xác minh email',
      (tester) async {
    tester.view.physicalSize = const Size(412, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tokens = TokenStore();
    final api = _FakePinServerApi(tokens);
    final vault = Vault(iterations: 1200);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: _InMemoryCache(vault), push: PushService(api));

    await session.login('quy@example.com', 'matkhau123');

    // Sai 5 lần liên tiếp -> khóa 30 giây
    for (var i = 0; i < 4; i++) {
      final r = await session.submitLoginPin('999999');
      expect(r.ok, false);
      expect(r.lockedSeconds, 0);
    }
    final r5 = await session.submitLoginPin('999999');
    expect(r5.lockedSeconds, 30);

    // Giả lập tắt app mở lại -> khóa 30 giây trên máy chủ vẫn còn hiệu lực
    await session.cancelPendingPin();
    await session.login('quy@example.com', 'matkhau123');
    expect(session.pinLockedSeconds, 30);

    // Đẩy thời gian máy chủ qua các mốc khóa để chạm lần sai thứ 10 -> hủy phiên & buộc Quên PIN
    final durations = [30, 60, 300, 900, 3600];
    for (final d in durations) {
      api.now = api.now.add(Duration(seconds: d + 1));
      await session.submitLoginPin('999999');
    }
    expect(session.pinResetRequired, true, reason: 'Lần sai thứ 10 buộc đặt lại PIN qua email');

    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: session,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Consumer<Session>(
            builder: (_, s, __) => switch (s.status) {
              SessionStatus.awaitingPin => Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const LockScreen(isLoginStep: true)),
                ),
              SessionStatus.ready => const Scaffold(body: Center(child: Text('VAO_APP_THANH_CONG'))),
              _ => const Scaffold(body: Center(child: Text('MAN_DANG_NHAP'))),
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Bấm "Quên mã PIN?" trên màn PIN -> gửi OTP tới email -> nhập sai OTP bị chặn -> nhập đúng OTP -> tạo PIN mới (2 lần) -> vào app
    await tester.tap(find.byKey(const ValueKey('forgot_pin_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('q**y@example.com'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('forgot_pin_otp_field')), '000000');
    await tester.tap(find.text('Xác minh mã'));
    await tester.pumpAndSettle();
    expect(find.text('Mã xác minh không đúng'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('forgot_pin_otp_field')), api.lastSentEmailOtp!);
    await tester.tap(find.text('Xác minh mã'));
    await tester.pumpAndSettle();

    expect(find.text('Tạo mã PIN mới (6 số)'), findsOneWidget);
    await _enterDigits(tester, '482604');
    expect(find.text('Nhập lại mã PIN mới'), findsOneWidget);
    await _enterDigits(tester, '482604');

    expect(find.text('VAO_APP_THANH_CONG'), findsOneWidget);
    expect(api.usersByEmail['quy@example.com']!.pin, '482604');
  });
}
