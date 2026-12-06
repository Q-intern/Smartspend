// Kiểm thử tích hợp: chạy server (dart run bin/server.dart) với CSDL thật rồi chạy `dart test`.
// Biến môi trường API_URL (mặc định http://localhost:8080/api/v1).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

final base = Platform.environment['API_URL'] ?? 'http://localhost:8080/api/v1';
final rnd = Random();
String uid() => const Uuid().v4();

class Api {
  String? access;
  String? refresh;
  Map<String, dynamic>? user;

  Map<String, String> get _h => {
        'content-type': 'application/json',
        if (access != null) 'authorization': 'Bearer $access',
      };

  Future<(int, dynamic)> call(String method, String path, [Object? body]) async {
    final uri = Uri.parse('$base$path');
    final req = http.Request(method, uri)..headers.addAll(_h);
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await req.send());
    final text = utf8.decode(res.bodyBytes);
    return (res.statusCode, text.isEmpty ? null : (res.headers['content-type']?.contains('json') == true ? jsonDecode(text) : text));
  }

  Future<(int, dynamic)> get(String p) => call('GET', p);
  Future<(int, dynamic)> post(String p, [Object? b]) => call('POST', p, b ?? {});
  Future<(int, dynamic)> patch(String p, Object b) => call('PATCH', p, b);
  Future<(int, dynamic)> delete(String p, [Object? b]) => call('DELETE', p, b);

  Future<http.Response> upload(String txId, List<int> bytes) => http.post(Uri.parse('$base/transactions/$txId/attachments'),
      headers: {'authorization': 'Bearer $access', 'content-type': 'application/octet-stream'}, body: bytes);

  static int _phoneSeq = 0;
  static String uniquePhone() {
    final n = ((DateTime.now().microsecondsSinceEpoch + (++_phoneSeq) * 97) % 100000000).toString().padLeft(8, '0');
    return '09$n';
  }

  static Future<Api> register([String? email, String? phone, String pin = '246810']) async {
    final a = Api();
    final (s, b) = await a.post('/auth/register', {
      'full_name': 'Người Thử ${rnd.nextInt(9999)}',
      'email': email ?? 'test${DateTime.now().microsecondsSinceEpoch}${rnd.nextInt(999)}@example.com',
      'phone': phone ?? uniquePhone(),
      'password': 'matkhau123',
      'terms_accepted': true,
      'age_confirmed': true,
      'min_age': 16,
      'terms_version': '2026-11-30',
      'doc_sha256': 'sha256_test_doc',
    });
    expect(s, 201, reason: '$b');
    expect(b['pin_status'], 'setup_required', reason: 'đăng ký xong bắt buộc tạo PIN trước khi cấp access_token');
    expect(b['access_token'], isNull);

    a.access = b['pin_ticket'] as String;
    final (ps, pb) = await a.post('/auth/pin/setup', {'pin': pin});
    expect(ps, 200, reason: '$pb');
    a.access = pb['access_token'] as String;
    a.refresh = pb['refresh_token'] as String;
    a.user = pb['user'] as Map<String, dynamic>;
    return a;
  }
}

Future<Map<String, dynamic>> catByName(Api a, String name) async {
  final (_, b) = await a.get('/categories?include_hidden=true');
  return (b['items'] as List).cast<Map<String, dynamic>>().firstWhere((c) => c['name'] == name);
}

Future<Map<String, dynamic>> cashWallet(Api a) async {
  final (_, b) = await a.get('/wallets');
  return (b['items'] as List).cast<Map<String, dynamic>>().firstWhere((w) => w['name'] == 'Tiền mặt');
}

Future<Map<String, dynamic>> addTx(Api a, {required String wallet, required String cat, int amount = 50000,
    String type = 'expense', String? note, String? key, DateTime? at}) async {
  final (s, b) = await a.post('/transactions', {
    'idempotency_key': key ?? uid(),
    'type': type,
    'amount': amount,
    'wallet_id': wallet,
    'category_id': cat,
    if (note != null) 'note': note,
    if (at != null) 'occurred_at': at.toUtc().toIso8601String(),
  });
  expect(s, anyOf(200, 201), reason: '$b');
  return b;
}

void main() {
  group('1.1 Đăng ký', () {
    test('mật khẩu yếu, SĐT sai, chưa đồng ý điều khoản, email/SĐT trùng đều bị từ chối; hợp lệ lưu chuẩn hóa', () async {
      final a = Api();
      var (s, b) = await a.post('/auth/register', {
        'full_name': 'A',
        'email': 'x@y.vn',
        'phone': Api.uniquePhone(),
        'password': 'abcdefgh',
        'terms_accepted': true,
        'age_confirmed': true,
      });
      expect(s, 400);
      expect(b['error']['code'], 'weak_password');

      (s, b) = await a.post('/auth/register', {
        'full_name': 'A',
        'email': 'sai-dinh-dang',
        'phone': Api.uniquePhone(),
        'password': 'abc12345',
        'terms_accepted': true,
        'age_confirmed': true,
      });
      expect(s, 400);

      // Sai định dạng SĐT
      (s, b) = await a.post('/auth/register', {
        'full_name': 'A',
        'email': 'ok${uid()}@example.com',
        'phone': '012345',
        'password': 'abc12345',
        'terms_accepted': true,
        'age_confirmed': true,
      });
      expect([s, b['error']['code']], [400, 'invalid_phone']);

      // Chưa tích đồng ý điều khoản
      (s, b) = await a.post('/auth/register', {
        'full_name': 'A',
        'email': 'ok${uid()}@example.com',
        'phone': Api.uniquePhone(),
        'password': 'abc12345',
        'terms_accepted': false,
      });
      expect([s, b['error']['code']], [400, 'terms_required']);

      // Hợp lệ: chuẩn hóa SĐT về +84..., lưu thời điểm và phiên bản đồng ý, đăng nhập được bằng cả SĐT
      final email = 'dup${DateTime.now().microsecondsSinceEpoch}@example.com';
      final localPhone = Api.uniquePhone();
      final reg = await Api.register(email, localPhone);
      expect(reg.user!['phone'], '+84${localPhone.substring(1)}');
      expect(reg.user!['terms_version'], '2026-11-30');
      expect(reg.user!['terms_accepted_at'], isNotNull);

      // Email trùng -> 409 email_taken
      (s, b) = await a.post('/auth/register', {
        'full_name': 'B',
        'email': email.toUpperCase(),
        'phone': Api.uniquePhone(),
        'password': 'abc12345',
        'terms_accepted': true,
        'age_confirmed': true,
      });
      expect([s, b['error']['code']], [409, 'email_taken']);

      // SĐT trùng (dù gửi dạng +84 hay 0...) -> 409 phone_taken
      (s, b) = await a.post('/auth/register', {
        'full_name': 'C',
        'email': 'other${uid()}@example.com',
        'phone': '+84${localPhone.substring(1)}',
        'password': 'abc12345',
        'terms_accepted': true,
        'age_confirmed': true,
      });
      expect([s, b['error']['code']], [409, 'phone_taken']);

      // Đăng nhập bằng SĐT dạng 0... -> chỉ trả về pin_ticket (chưa có access_token)
      (s, b) = await a.post('/auth/login', {'identifier': localPhone, 'password': 'matkhau123'});
      expect(s, 200);
      expect(b['pin_status'], 'required');
      expect(b['access_token'], isNull);
    });

    test('tạo sẵn 12 danh mục mặc định và ví Tiền mặt', () async {
      final a = await Api.register();
      final (_, c) = await a.get('/categories');
      expect((c['items'] as List).length, 12);
      final (_, w) = await a.get('/wallets');
      expect((w['items'] as List).single['name'], 'Tiền mặt');
    });
  });

  group('1.2 Đăng nhập và phiên', () {
    test('sai 5 lần thì khóa 15 phút, thông báo lỗi chung', () async {
      final email = 'lock${DateTime.now().microsecondsSinceEpoch}@example.com';
      await Api.register(email);
      final a = Api();
      for (var i = 0; i < 4; i++) {
        final (s, b) = await a.post('/auth/login', {'email': email, 'password': 'sai123456'});
        expect(s, 401);
        expect(b['error']['message'], 'Email hoặc mật khẩu không đúng');
      }
      // Lần sai thứ 5 khóa tài khoản và báo ngay.
      var (s, b) = await a.post('/auth/login', {'email': email, 'password': 'sai123456'});
      expect(s, 429);
      expect(b['error']['code'], 'login_locked');
      // Đang khóa thì mật khẩu đúng cũng không vào được.
      (s, b) = await a.post('/auth/login', {'email': email, 'password': 'matkhau123'});
      expect(s, 429);
      expect(b['error']['code'], 'login_locked');
      // Email không tồn tại cũng bị khóa ở lần thứ 5, không phân biệt được với email có thật.
      final ghost = 'khongco${uid()}@example.com';
      for (var i = 0; i < 4; i++) {
        (s, b) = await a.post('/auth/login', {'email': ghost, 'password': 'sai123456'});
        expect(s, 401);
      }
      (s, b) = await a.post('/auth/login', {'email': ghost, 'password': 'sai123456'});
      expect(s, 429);
      expect(b['error']['code'], 'login_locked');
    });

    test('email không tồn tại trả cùng thông báo', () async {
      final (s, b) = await Api().post('/auth/login', {'email': 'khongco${uid()}@example.com', 'password': 'x1234567'});
      expect(s, 401);
      expect(b['error']['message'], 'Email hoặc mật khẩu không đúng');
    });

    test('refresh token xoay vòng; dùng lại token cũ thì hủy toàn bộ phiên', () async {
      final a = await Api.register();
      final old = a.refresh!;
      var (s, b) = await a.post('/auth/refresh', {'refresh_token': old});
      expect(s, 200);
      final newer = b['refresh_token'] as String;
      expect(newer, isNot(old));
      (s, b) = await a.post('/auth/refresh', {'refresh_token': old});
      expect(s, 401);
      expect(b['error']['code'], 'session_revoked');
      (s, b) = await a.post('/auth/refresh', {'refresh_token': newer});
      expect(s, 401, reason: 'token mới cũng bị hủy');
    });

    test('đăng xuất hủy refresh token; thiếu/sai token bị chặn', () async {
      final a = await Api.register();
      var (s, _) = await a.post('/auth/logout', {'refresh_token': a.refresh});
      expect(s, 204);
      (s, _) = await a.post('/auth/refresh', {'refresh_token': a.refresh});
      expect(s, 401);
      final anon = Api();
      (s, _) = await anon.get('/wallets');
      expect(s, 401);
      anon.access = '${a.access!.substring(0, a.access!.length - 3)}abc';
      (s, _) = await anon.get('/wallets');
      expect(s, 401);
    });
  });

  group('3.1 Ví', () {
    test('tạo ví có số dư ban đầu, không trùng tên, lưu trữ, xóa, điều chỉnh', () async {
      final a = await Api.register();
      var (s, b) = await a.post('/wallets', {'name': 'MoMo', 'type': 'ewallet', 'initial_balance': 500000});
      expect(s, 201);
      expect(b['balance'], 500000);
      final momo = b['id'];
      (s, b) = await a.post('/wallets', {'name': 'momo', 'type': 'bank'});
      expect(s, 409);
      (s, b) = await a.patch('/wallets/$momo', {'balance': 1});
      expect(s, 400, reason: 'không sửa trực tiếp số dư');
      (s, b) = await a.post('/wallets/$momo/adjust', {'balance': 450000});
      expect(b['balance'], 450000);
      (s, b) = await a.post('/wallets/$momo/adjust', {'balance': -10000000000});
      expect(s, 400, reason: 'mỗi lần điều chỉnh chênh lệch tối đa 10 tỷ');
      expect(b['error']['message'], contains('10 tỷ'));
      (s, b) = await a.get('/transactions');
      expect(b['totals']['income'], 0, reason: 'số dư ban đầu không tính vào tổng thu');
      expect(b['totals']['expense'], 0, reason: 'điều chỉnh số dư không tính vào tổng chi');
      // Giao dịch hệ thống (số dư ban đầu, điều chỉnh số dư) không sửa, không xóa được, kể cả khi xóa nhiều.
      final sysIds = [for (final t in b['items'] as List) if (t['source'] == 'system') t['id'] as String];
      expect(sysIds.length, 2);
      (s, b) = await a.patch('/transactions/${sysIds.first}', {'amount': 1000});
      expect([s, b['error']['code']], [400, 'system_transaction']);
      (s, b) = await a.delete('/transactions/${sysIds.first}');
      expect([s, b['error']['code']], [400, 'system_transaction']);
      final normal = await addTx(a, wallet: momo, cat: (await catByName(a, 'Ăn uống'))['id'], amount: 20000);
      (s, b) = await a.post('/transactions/bulk-delete', {'ids': [normal['id'], sysIds.last]});
      expect([s, b['error']['code']], [400, 'system_transaction']);
      (s, b) = await a.get('/transactions/${normal['id']}');
      expect(b['deleted_at'], isNull, reason: 'có giao dịch hệ thống thì không xóa giao dịch nào');
      (s, b) = await a.delete('/wallets/$momo');
      expect(s, 409, reason: 'ví đã có giao dịch');
      final cash = await cashWallet(a);
      (s, b) = await a.post('/wallets/$momo/archive');
      expect(s, 200);
      (s, b) = await a.post('/wallets/${cash['id']}/archive');
      expect(s, 409, reason: 'phải giữ một ví đang dùng');
      (s, b) = await a.post('/wallets/$momo/unarchive');
      (s, b) = await a.post('/wallets', {'name': 'Ví trống', 'type': 'cash'});
      (s, _) = await a.delete('/wallets/${b['id']}');
      expect(s, 204);
      // Giao dịch hệ thống không tính vào báo cáo thu chi.
      (s, b) = await a.get('/reports/summary?period=month');
      expect(b['income'], 0);
    });
  });

  group('3.2 Danh mục', () {
    test('mặc định chỉ ẩn; xóa danh mục có giao dịch phải chuyển sang danh mục khác', () async {
      final a = await Api.register();
      final food = await catByName(a, 'Ăn uống');
      var (s, b) = await a.patch('/categories/${food['id']}', {'name': 'Đồ ăn'});
      expect(s, 400);
      (s, b) = await a.delete('/categories/${food['id']}');
      expect(s, 400);
      (s, b) = await a.patch('/categories/${food['id']}', {'is_hidden': true});
      expect(b['is_hidden'], true);
      (s, b) = await a.post('/categories', {'name': 'Cà phê', 'type': 'expense', 'icon': 'coffee', 'color': '#6F4E37'});
      expect(s, 201);
      final cafe = b['id'];
      (s, b) = await a.post('/categories', {'name': 'cà phê', 'type': 'expense'});
      expect(s, 409);
      (s, b) = await a.post('/categories', {'name': '<script>', 'type': 'expense'});
      expect(s, 400);
      final w = await cashWallet(a);
      await addTx(a, wallet: w['id'], cat: cafe, amount: 30000);
      (s, b) = await a.delete('/categories/$cafe');
      expect(s, 409);
      expect(b['error']['code'], 'category_in_use');
      final income = await catByName(a, 'Lương');
      (s, b) = await a.delete('/categories/$cafe?move_to=${income['id']}');
      expect(s, 400, reason: 'phải cùng loại');
      final other = await catByName(a, 'Chi khác');
      (s, b) = await a.delete('/categories/$cafe?move_to=${other['id']}');
      expect(s, 200);
      expect(b['moved_transactions'], 1);

      // Danh mục chỉ còn giao dịch đã xóa: app thấy 0 giao dịch, xóa thẳng được;
      // giao dịch đã xóa được chuyển sang "Chi khác" để không mất dữ liệu.
      (s, b) = await a.post('/categories', {'name': 'Tạm', 'type': 'expense'});
      final tmp = b['id'];
      final t = await addTx(a, wallet: w['id'], cat: tmp, amount: 10000);
      await a.delete('/transactions/${t['id']}');
      (s, b) = await a.get('/categories');
      expect((b['items'] as List).firstWhere((c) => c['id'] == tmp)['tx_count'], 0);
      (s, b) = await a.delete('/categories/$tmp');
      expect(s, 200, reason: '$b');
      (s, b) = await a.post('/transactions/${t['id']}/restore');
      expect(b['category_id'], other['id']);
    });

    test('không xóa được danh mục là danh mục duy nhất của một ngân sách', () async {
      final a = await Api.register();
      var (s, b) = await a.post('/categories', {'name': 'Trà sữa', 'type': 'expense'});
      final tea = b['id'];
      (s, b) = await a.post('/categories', {'name': 'Bánh ngọt', 'type': 'expense'});
      final cake = b['id'];
      (s, b) = await a.post('/budgets',
          {'name': 'Trà sữa tháng', 'amount_limit': 300000, 'period': 'month', 'scope': 'categories', 'category_ids': [tea]});
      expect(s, 201, reason: '$b');
      final only = b['id'];
      (s, b) = await a.post('/budgets', {
        'name': 'Ăn vặt', 'amount_limit': 500000, 'period': 'week', 'scope': 'categories', 'category_ids': [tea, cake]
      });
      expect(s, 201, reason: '$b');
      final both = b['id'];
      (s, b) = await a.delete('/categories/$tea');
      expect(s, 409);
      expect(b['error']['code'], 'category_in_budget');
      expect(b['error']['message'], contains('Trà sữa tháng'));
      // Xóa ngân sách chỉ có danh mục này thì xóa được danh mục; ngân sách còn lại bớt đi danh mục đó.
      (s, b) = await a.delete('/budgets/$only');
      expect(s, 204);
      (s, b) = await a.delete('/categories/$tea');
      expect(s, 200, reason: '$b');
      (s, b) = await a.get('/budgets/$both');
      expect(b['category_ids'], [cake]);
    });
  });

  group('4.x Giao dịch', () {
    test('thêm, chống gửi trùng, kiểm tra dữ liệu, sửa, xóa mềm, hoàn tác', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final salary = await catByName(a, 'Lương');
      final key = uid();
      final t1 = await addTx(a, wallet: w['id'], cat: food['id'], amount: 50000, note: 'Ăn phở', key: key);
      expect(t1['warnings'], contains('over_balance'));
      final again = await addTx(a, wallet: w['id'], cat: food['id'], amount: 50000, note: 'Ăn phở', key: key);
      expect(again['duplicate'], true);
      expect(again['id'], t1['id']);
      expect((await cashWallet(a))['balance'], -50000);

      var (s, b) = await a.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 1000, 'wallet_id': w['id'], 'category_id': salary['id']});
      expect(s, 400, reason: 'loại không khớp danh mục');
      (s, b) = await a.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 0, 'wallet_id': w['id'], 'category_id': food['id']});
      expect(s, 400);
      (s, b) = await a.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 10000000001, 'wallet_id': w['id'], 'category_id': food['id']});
      expect(s, 400);
      expect(b['error']['message'], 'Số tiền tối đa 10 tỷ đồng', reason: 'báo rõ giới hạn số tiền');
      (s, b) = await a.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 1000, 'wallet_id': w['id'], 'category_id': food['id'],
        'note': 'x' * 201});
      expect(s, 400);
      (s, b) = await a.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 1000, 'wallet_id': w['id'], 'category_id': food['id'],
        'occurred_at': DateTime.now().add(const Duration(days: 5)).toUtc().toIso8601String()});
      expect(s, 400);

      (s, b) = await a.patch('/transactions/${t1['id']}', {'amount': 70000});
      expect(b['amount'], 70000);
      expect((await cashWallet(a))['balance'], -70000);
      (s, b) = await a.patch('/transactions/${t1['id']}', {'type': 'income', 'category_id': salary['id']});
      expect((await cashWallet(a))['balance'], 70000);
      (s, b) = await a.delete('/transactions/${t1['id']}');
      expect(s, 200);
      expect((await cashWallet(a))['balance'], 0);
      (s, b) = await a.post('/transactions/${t1['id']}/restore');
      expect(s, 200);
      expect((await cashWallet(a))['balance'], 70000);
    });

    test('tìm không dấu, lọc, phân trang, tổng thu chi', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final car = await catByName(a, 'Đi lại');
      for (var i = 0; i < 7; i++) {
        await addTx(a, wallet: w['id'], cat: food['id'], amount: 10000 + i, note: 'Phở bò $i');
      }
      await addTx(a, wallet: w['id'], cat: car['id'], amount: 20000, note: 'Đổ xăng');
      var (s, b) = await a.get('/transactions?q=PHO&limit=5');
      expect((b['items'] as List).length, 5);
      expect(b['totals']['count'], 7);
      expect(b['next_cursor'], isNotNull);
      (s, b) = await a.get('/transactions?q=PHO&limit=5&cursor=${b['next_cursor']}');
      expect((b['items'] as List).length, 2);
      expect(b['next_cursor'], isNull);
      (s, b) = await a.get('/transactions?category_id=${car['id']}');
      expect(b['totals']['expense'], 20000);
      (s, b) = await a.get('/transactions?q=%25');
      expect(b['totals']['count'], 0, reason: 'ký tự % chỉ là dữ liệu');
      (s, b) = await a.get('/transactions?limit=1000');
      expect((b['items'] as List).length, lessThanOrEqualTo(50));
    });

    test('xóa nhiều giao dịch', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final ids = [for (var i = 0; i < 3; i++) (await addTx(a, wallet: w['id'], cat: food['id']))['id']];
      final (s, b) = await a.post('/transactions/bulk-delete', {'ids': ids});
      expect(s, 200);
      expect((await cashWallet(a))['balance'], 0);
    });
  });

  group('Bảo mật: không truy cập được dữ liệu người khác', () {
    test('IDOR trên ví, danh mục, giao dịch, ảnh, ngân sách', () async {
      final a = await Api.register();
      final b = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final t = await addTx(a, wallet: w['id'], cat: food['id']);
      final up = await a.upload(t['id'], img.encodePng(img.Image(width: 20, height: 20)));
      final att = jsonDecode(up.body);
      expect((await b.get('/transactions/${t['id']}')).$1, 404);
      expect((await b.patch('/transactions/${t['id']}', {'amount': 1})).$1, 404);
      expect((await b.delete('/transactions/${t['id']}')).$1, 404);
      expect((await b.get('/attachments/${att['id']}')).$1, 404);
      expect((await b.delete('/attachments/${att['id']}')).$1, 404);
      expect((await b.patch('/wallets/${w['id']}', {'name': 'hack'})).$1, 404);
      expect((await b.patch('/categories/${food['id']}', {'is_hidden': true})).$1, 404);
      // Dùng ví/danh mục của A để ghi giao dịch cho B.
      final bw = await cashWallet(b);
      var (s, _) = await b.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 1000, 'wallet_id': w['id'], 'category_id': food['id']});
      expect(s, 400);
      (s, _) = await b.post('/transactions', {
        'idempotency_key': uid(), 'type': 'expense', 'amount': 1000, 'wallet_id': bw['id'], 'category_id': food['id']});
      expect(s, 400);
      (s, _) = await b.post('/budgets', {'name': 'x', 'amount_limit': 100000, 'period': 'month', 'scope': 'categories',
        'category_ids': [food['id']]});
      expect(s, 400);
      // Cố gửi user_id trong body cũng không có tác dụng.
      final (_, wb) = await b.post('/wallets', {'name': 'Ví B', 'type': 'cash', 'user_id': a.user!['id']});
      final (_, wa) = await a.get('/wallets');
      expect((wa['items'] as List).any((x) => x['id'] == wb['id']), false);
    });
  });

  group('UC06.1 Ảnh giao dịch', () {
    test('nhận ảnh thật, đổi sang JPEG, xóa EXIF, tối đa 3 ảnh, từ chối tệp giả', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final t = await addTx(a, wallet: w['id'], cat: food['id'], note: 'Bánh mì');
      final big = img.Image(width: 3000, height: 2000);
      img.fill(big, color: img.ColorRgb8(200, 120, 40));
      big.exif.imageIfd['Make'] = 'CameraThu';
      big.exif.gpsIfd['GPSLatitude'] = 21.0;
      final jpg = img.encodeJpg(big, quality: 70);
      var res = await a.upload(t['id'], jpg);
      expect(res.statusCode, 201, reason: res.body);
      final att = jsonDecode(res.body);
      expect(att['mime_type'], 'image/jpeg');
      expect(att['width'], 1600);
      final dl = await http.get(Uri.parse('$base/attachments/${att['id']}'), headers: {'authorization': 'Bearer ${a.access}'});
      expect(dl.statusCode, 200);
      expect(dl.headers['content-type'], 'image/jpeg');
      final decoded = img.decodeJpg(Uint8List.fromList(dl.bodyBytes))!;
      expect(decoded.exif.imageIfd['Make'], isNull, reason: 'EXIF phải bị xóa');
      expect(decoded.exif.gpsIfd.isEmpty, true);

      res = await a.upload(t['id'], utf8.encode('<?php echo 1; ?>'));
      expect(res.statusCode, 415);
      res = await a.upload(t['id'], [0xFF, 0xD8, 0xFF, 0x00, 0x01, 0x02]);
      expect(res.statusCode, 415, reason: 'chữ ký JPEG nhưng nội dung hỏng');
      res = await a.upload(t['id'], img.encodePng(img.Image(width: 10, height: 10)));
      res = await a.upload(t['id'], img.encodePng(img.Image(width: 10, height: 10)));
      expect(res.statusCode, 201);
      res = await a.upload(t['id'], img.encodePng(img.Image(width: 10, height: 10)));
      expect(res.statusCode, 409);
      res = await a.upload(t['id'], List.filled(5 * 1024 * 1024 + 10, 0));
      expect(res.statusCode, anyOf(409, 413));
      // Xóa mềm giao dịch vẫn giữ ảnh để hoàn tác.
      await a.delete('/transactions/${t['id']}');
      await a.post('/transactions/${t['id']}/restore');
      final (_, d) = await a.get('/transactions/${t['id']}');
      expect((d['attachments'] as List).length, 3);
      final (s, _) = await a.delete('/attachments/${att['id']}');
      expect(s, 204);
    });
  });

  group('5.x Ngân sách và cảnh báo', () {
    test('tính mức đã dùng; cảnh báo 80% và 100% chỉ một lần; không tạo trùng', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final salary = await catByName(a, 'Lương');
      await addTx(a, wallet: w['id'], cat: salary['id'], type: 'income', amount: 5000000);
      var (s, b) = await a.post('/budgets', {'name': 'Tháng này', 'amount_limit': 1000000, 'period': 'month'});
      expect(s, 201);
      final budgetId = b['id'];
      (s, b) = await a.post('/budgets', {'name': 'Trùng', 'amount_limit': 2000000, 'period': 'month'});
      expect(s, 409);
      (s, b) = await a.post('/budgets', {'name': 'Ăn uống', 'amount_limit': 500000, 'period': 'week', 'scope': 'categories',
        'category_ids': [food['id']]});
      expect(s, 201);
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 850000);
      (s, b) = await a.get('/budgets/$budgetId');
      expect(b['spent'], 850000, reason: 'chỉ tính khoản chi');
      expect(b['status'], 'yellow');
      var (_, al) = await a.get('/alerts');
      final types = (al['items'] as List).map((x) => x['type']).toList();
      // Tháng 1.000.000đ: 85% -> chỉ cảnh báo 80%. Tuần Ăn uống 500.000đ: 170% -> 80% và 100% (chỉ đẩy 1 thông báo).
      expect(types.where((t) => t == 'budget_80').length, 2);
      expect(types.where((t) => t == 'budget_100').length, 1);
      expect((al['items'] as List).firstWhere((x) => x['type'] == 'budget_100')['title'], 'Đã vượt ngân sách',
          reason: 'chi 850.000đ trên hạn mức 500.000đ là đã vượt');
      for (final x in al['items'] as List) {
        expect(RegExp(r'\d{4,}|\d\.\d{3}|\dđ').hasMatch(x['body'] as String), false, reason: 'không chứa số tiền');
      }
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 10000);
      (_, al) = await a.get('/alerts');
      expect((al['items'] as List).where((x) => x['type'] == 'budget_80').length, 2,
          reason: 'mỗi ngưỡng chỉ cảnh báo một lần trong kỳ');
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 200000);
      (_, al) = await a.get('/alerts');
      expect((al['items'] as List).where((x) => x['type'] == 'budget_100').length, 2);
      (s, _) = await a.delete('/budgets/$budgetId');
      expect(s, 204);
      final (_, list) = await a.get('/transactions');
      expect(list['totals']['count'], 4, reason: 'xóa ngân sách không xóa giao dịch');
    });

    test('ngưỡng tính theo số tiền thật: chưa đủ 80% thì chưa báo, còn tiền thì chưa báo vượt', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      var (s, b) = await a.post('/budgets', {'name': 'Quá lớn', 'amount_limit': 20000000000, 'period': 'month'});
      expect(s, 400);
      expect(b['error']['message'], 'Hạn mức tối đa 10 tỷ đồng');
      (s, b) = await a.post('/budgets', {'name': 'Ăn uống', 'amount_limit': 500000, 'period': 'month', 'scope': 'categories',
        'category_ids': [food['id']]});
      expect(s, 201);
      final id = b['id'];
      Future<List<String>> alertTypes() async {
        final (_, al) = await a.get('/alerts');
        return (al['items'] as List).map((x) => x['type'] as String).toList();
      }

      await addTx(a, wallet: w['id'], cat: food['id'], amount: 399800);
      (s, b) = await a.get('/budgets/$id');
      expect(b['percent'], 79.9, reason: '79,96% làm tròn xuống, không hiện 80%');
      expect(b['status'], 'green');
      expect(await alertTypes(), isEmpty, reason: 'chưa chi đủ 80% hạn mức');
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 200);
      expect(await alertTypes(), ['budget_80'], reason: 'chi đúng 400.000đ = 80% thì báo');
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 99750);
      (s, b) = await a.get('/budgets/$id');
      expect(b['remaining'], 250);
      expect(b['percent'], 99.9);
      expect(b['status'], 'yellow');
      expect(await alertTypes(), isNot(contains('budget_100')), reason: 'còn 250đ thì chưa báo vượt ngân sách');
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 250);
      (s, b) = await a.get('/budgets/$id');
      expect(b['percent'], 100.0);
      expect(b['status'], 'red');
      expect((await alertTypes()).where((t) => t == 'budget_100').length, 1);
      final (_, al) = await a.get('/alerts');
      expect((al['items'] as List).firstWhere((x) => x['type'] == 'budget_100')['title'], 'Đã dùng hết ngân sách',
          reason: 'chi đúng bằng hạn mức là dùng hết, chưa vượt');
    });

    test('mức đã dùng giảm dưới ngưỡng thì gỡ cảnh báo; chạm lại ngưỡng thì báo lại', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final transport = await catByName(a, 'Đi lại');
      final salary = await catByName(a, 'Lương');
      var (s, b) = await a.post('/budgets', {'name': 'Ăn uống', 'amount_limit': 500000, 'period': 'month', 'scope': 'categories',
        'category_ids': [food['id']]});
      expect(s, 201);
      final budgetId = b['id'];
      Future<List<String>> types() async {
        final (_, al) = await a.get('/alerts');
        return [for (final x in al['items'] as List) x['type'] as String]..sort();
      }

      // Nhập 400.000đ (80%) rồi xóa: cảnh báo không còn đúng bị gỡ; nhập lại thì báo lại.
      var tx = await addTx(a, wallet: w['id'], cat: food['id'], amount: 400000);
      expect(await types(), ['budget_80']);
      (s, _) = await a.delete('/transactions/${tx['id']}');
      expect(s, 200);
      expect(await types(), isEmpty, reason: 'khoản chi gây cảnh báo đã bị xóa');
      tx = await addTx(a, wallet: w['id'], cat: food['id'], amount: 400000);
      expect(await types(), ['budget_80'], reason: 'chạm lại ngưỡng thì báo lại');

      // Xóa rồi hoàn tác: gỡ rồi báo lại.
      await a.delete('/transactions/${tx['id']}');
      expect(await types(), isEmpty);
      (s, _) = await a.post('/transactions/${tx['id']}/restore');
      expect(s, 200);
      expect(await types(), ['budget_80']);

      // Sửa bớt tiền, đổi danh mục, đổi thành khoản thu: đều gỡ; sửa lại thì báo lại.
      await a.patch('/transactions/${tx['id']}', {'amount': 100000});
      expect(await types(), isEmpty);
      await a.patch('/transactions/${tx['id']}', {'amount': 600000});
      expect(await types(), ['budget_100', 'budget_80']);
      await a.patch('/transactions/${tx['id']}', {'category_id': transport['id']});
      expect(await types(), isEmpty, reason: 'chuyển sang danh mục ngoài ngân sách');
      await a.patch('/transactions/${tx['id']}', {'category_id': food['id']});
      expect(await types(), ['budget_100', 'budget_80']);
      (s, _) = await a.patch('/transactions/${tx['id']}', {'type': 'income', 'category_id': salary['id']});
      expect(s, 200);
      expect(await types(), isEmpty, reason: 'khoản chi đổi thành khoản thu');
      await a.patch('/transactions/${tx['id']}', {'type': 'expense', 'category_id': food['id'], 'amount': 450000});
      expect(await types(), ['budget_80']);

      // Tăng hạn mức: 450.000 / 1.000.000 = 45% -> gỡ; giảm lại thì báo lại.
      (s, _) = await a.patch('/budgets/$budgetId', {'amount_limit': 1000000});
      expect(s, 200);
      expect(await types(), isEmpty);
      await a.patch('/budgets/$budgetId', {'amount_limit': 500000});
      expect(await types(), ['budget_80']);

      // Xóa nhiều giao dịch cũng gỡ.
      (s, _) = await a.post('/transactions/bulk-delete', {'ids': [tx['id']]});
      expect(s, 200);
      expect(await types(), isEmpty);
    });

    test('xóa danh mục làm hai ngân sách trùng phạm vi: vẫn sửa được tên, hạn mức; xóa ngân sách thì gỡ cảnh báo', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final transport = await catByName(a, 'Đi lại');
      var (s, b) = await a.post('/categories', {'name': 'Cà phê', 'type': 'expense', 'icon': 'food', 'color': '#D9822B'});
      final cafe = b['id'];
      (s, b) = await a.post('/budgets', {'name': 'NS cà phê', 'amount_limit': 100000, 'period': 'month', 'scope': 'categories',
        'category_ids': [cafe]});
      final budgetA = b['id'];
      (s, b) = await a.post('/budgets', {'name': 'NS ăn uống', 'amount_limit': 2000000, 'period': 'month', 'scope': 'categories',
        'category_ids': [food['id']]});
      expect(s, 201);
      await addTx(a, wallet: w['id'], cat: cafe, amount: 90000);
      (s, _) = await a.delete('/categories/$cafe?move_to=${food['id']}');
      expect(s, 200);
      // Hai ngân sách giờ cùng phạm vi Ăn uống. App luôn gửi kèm danh mục khi sửa tên, hạn mức.
      (s, b) = await a.patch('/budgets/$budgetA', {'name': 'NS cà phê', 'amount_limit': 120000, 'category_ids': [food['id']]});
      expect(s, 200, reason: '$b');
      expect(b['amount_limit'], 120000);
      (s, _) = await a.patch('/budgets/$budgetA', {'category_ids': [food['id'], transport['id']]});
      expect(s, 200);
      (s, b) = await a.patch('/budgets/$budgetA', {'category_ids': [food['id']]});
      expect(s, 409, reason: 'đổi danh mục thành trùng với ngân sách khác thì vẫn bị chặn');
      expect(b['error']['code'], 'duplicate_budget');

      // 90.000 / 120.000 = 75%; thêm 10.000 -> 83% -> cảnh báo 80%. Xóa ngân sách thì cảnh báo của nó cũng được gỡ.
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 10000);
      var (_, al) = await a.get('/alerts');
      expect((al['items'] as List).where((x) => x['budget_id'] == budgetA).length, 1);
      (s, _) = await a.delete('/budgets/$budgetA');
      expect(s, 204);
      (_, al) = await a.get('/alerts');
      expect((al['items'] as List).where((x) => x['type'] == 'budget_80' || x['type'] == 'budget_100'), isEmpty);
      expect(al['unread_count'], 0);
    });

    test('tắt cảnh báo trong cài đặt', () async {
      final a = await Api.register();
      await a.patch('/settings', {'budget_alerts_enabled': false});
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      await a.post('/budgets', {'name': 'T', 'amount_limit': 100000, 'period': 'month'});
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 200000);
      // Tạo thêm / sửa ngân sách khi đã vượt ngưỡng cũng không được cảnh báo.
      final (_, nb) = await a.post('/budgets', {'name': 'T2', 'amount_limit': 50000, 'period': 'week'});
      await a.patch('/budgets/${nb['id']}', {'amount_limit': 60000});
      final (_, al) = await a.get('/alerts');
      expect((al['items'] as List), isEmpty);
    });
  });

  group('6.3 Cảnh báo bất thường và dự báo', () {
    test('khoản chi lớn bất thường được gắn cờ; bấm "Bình thường" thì lần sau không báo', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final amounts = [30000, 35000, 40000, 32000, 38000, 36000];
      for (var i = 0; i < amounts.length; i++) {
        // Khoản đầu cố định 20 ngày trước để luôn đủ 2 tuần dữ liệu cho phần kiểm tra dự báo cuối ca.
        await addTx(a, wallet: w['id'], cat: food['id'], amount: amounts[i],
            at: DateTime.now().subtract(Duration(days: i == 0 ? 20 : rnd.nextInt(20) + 1)));
      }
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 900000);
      var (_, al) = await a.get('/alerts');
      final anomaly = (al['items'] as List).firstWhere((x) => x['type'] == 'anomaly');
      final (s, _) = await a.post('/alerts/${anomaly['id']}/feedback', {'feedback': 'normal'});
      expect(s, 204);
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 950000);
      (_, al) = await a.get('/alerts');
      expect((al['items'] as List).where((x) => x['type'] == 'anomaly').length, 1);
      final (_, f) = await a.get('/ai/forecast');
      expect(f['enough_data'], true);
    });

    test('xóa khoản chi bị cảnh báo bất thường thì gỡ cảnh báo, hoàn tác thì xét lại; giữ lựa chọn "Bình thường"', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      for (final v in [30000, 35000, 40000, 32000, 38000, 36000]) {
        await addTx(a, wallet: w['id'], cat: food['id'], amount: v,
            at: DateTime.now().subtract(Duration(days: rnd.nextInt(20) + 1)));
      }
      Future<List> anomalies() async {
        final (_, al) = await a.get('/alerts');
        return (al['items'] as List).where((x) => x['type'] == 'anomaly').toList();
      }

      final big = await addTx(a, wallet: w['id'], cat: food['id'], amount: 900000);
      expect((await anomalies()).length, 1);
      var (s, _) = await a.delete('/transactions/${big['id']}');
      expect(s, 200);
      expect(await anomalies(), isEmpty, reason: 'khoản chi bị cảnh báo đã bị xóa');
      (s, _) = await a.post('/transactions/${big['id']}/restore');
      expect(s, 200);
      var list = await anomalies();
      expect(list.length, 1, reason: 'hoàn tác thì xét lại');
      expect(list.first['transaction_id'], big['id']);

      // Đã bấm "Bình thường": xóa khoản chi vẫn giữ cảnh báo (ghi nhớ lựa chọn), hoàn tác không báo thêm.
      (s, _) = await a.post('/alerts/${list.first['id']}/feedback', {'feedback': 'normal'});
      expect(s, 204);
      await a.delete('/transactions/${big['id']}');
      list = await anomalies();
      expect(list.length, 1);
      expect(list.first['feedback'], 'normal');
      await a.post('/transactions/${big['id']}/restore');
      expect((await anomalies()).length, 1);
    });

    test('sửa khoản chi: hết bất thường thì gỡ cảnh báo, thành bất thường thì báo lại; giữ lựa chọn "Bình thường"', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final transport = await catByName(a, 'Đi lại');
      final salary = await catByName(a, 'Lương');
      for (final v in [30000, 35000, 40000, 32000, 38000, 36000]) {
        await addTx(a, wallet: w['id'], cat: food['id'], amount: v,
            at: DateTime.now().subtract(Duration(days: rnd.nextInt(20) + 1)));
      }
      Future<List> anomalies() async {
        final (_, al) = await a.get('/alerts');
        return (al['items'] as List).where((x) => x['type'] == 'anomaly').toList();
      }

      final big = await addTx(a, wallet: w['id'], cat: food['id'], amount: 900000);
      final first = (await anomalies()).single;
      // Chỉ sửa ghi chú hoặc vẫn bất thường trong cùng danh mục: giữ nguyên cảnh báo cũ.
      await a.patch('/transactions/${big['id']}', {'note': 'đi ăn cưới'});
      await a.patch('/transactions/${big['id']}', {'amount': 850000});
      expect((await anomalies()).single['id'], first['id']);
      // Nhập nhầm rồi sửa lại số tiền: hết bất thường -> gỡ.
      var (s, _) = await a.patch('/transactions/${big['id']}', {'amount': 35000});
      expect(s, 200);
      expect(await anomalies(), isEmpty);
      // Sửa thành bất thường -> báo như khoản chi mới.
      await a.patch('/transactions/${big['id']}', {'amount': 950000});
      expect((await anomalies()).single['transaction_id'], big['id']);
      // Đổi sang danh mục chưa đủ dữ liệu, hoặc đổi thành khoản thu -> gỡ.
      await a.patch('/transactions/${big['id']}', {'category_id': transport['id']});
      expect(await anomalies(), isEmpty);
      await a.patch('/transactions/${big['id']}', {'category_id': food['id']});
      expect((await anomalies()).length, 1);
      await a.patch('/transactions/${big['id']}', {'type': 'income', 'category_id': salary['id']});
      expect(await anomalies(), isEmpty);
      await a.patch('/transactions/${big['id']}', {'type': 'expense', 'category_id': food['id']});
      final again = (await anomalies()).single;
      // Đã bấm "Bình thường": sửa số tiền vẫn giữ cảnh báo (ghi nhớ lựa chọn của người dùng).
      (s, _) = await a.post('/alerts/${again['id']}/feedback', {'feedback': 'normal'});
      expect(s, 204);
      await a.patch('/transactions/${big['id']}', {'amount': 40000});
      final kept = (await anomalies()).single;
      expect(kept['feedback'], 'normal');
    });

    test('chưa đủ 2 tuần dữ liệu thì không dự báo', () async {
      final a = await Api.register();
      final (_, f) = await a.get('/ai/forecast');
      expect(f['enough_data'], false);
      expect(f['message'], contains('Chưa đủ dữ liệu'));
    });

    test('kỳ ngân sách mới bắt đầu dưới 3 ngày thì chưa dự báo', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      // Có giao dịch từ hơn 2 tuần trước để đủ điều kiện dự báo.
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 20000, at: DateTime.now().subtract(const Duration(days: 20)));
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 30000);
      await a.post('/budgets', {'name': 'Tuần', 'amount_limit': 100000, 'period': 'week'});
      await a.post('/budgets', {'name': 'Tháng', 'amount_limit': 100000, 'period': 'month'});
      final (s, f) = await a.get('/ai/forecast');
      expect(s, 200);
      expect(f['enough_data'], true);
      final (_, bl) = await a.get('/budgets');
      final starts = {for (final x in bl['items'] as List) x['id']: DateTime.parse(x['period_start'] as String)};
      expect((f['items'] as List).length, 2);
      for (final x in f['items'] as List) {
        // Kết quả phụ thuộc ngày chạy test: tuần/tháng mới bắt đầu dưới 72 giờ thì phải chưa dự báo.
        final early = DateTime.now().toUtc().difference(starts[x['budget_id']]!).inHours < 72;
        expect(x['too_early'], early, reason: '${x['name']}');
        if (early) {
          expect(x['projected_total'], isNull);
          expect(x['will_exceed'], false);
        } else {
          expect(x['projected_total'], isNotNull);
        }
      }
    });
  });

  group('6.1 / 6.2 AI', () {
    test('nhập câu tự nhiên trả bản xem trước, không tự lưu', () async {
      final a = await Api.register();
      final food = await catByName(a, 'Ăn uống');
      final (s, b) = await a.post('/ai/parse', {'text': 'trưa nay ăn phở 50k, cà phê 25k'});
      expect(s, 200, reason: '$b');
      final items = (b['items'] as List).cast<Map<String, dynamic>>();
      expect(items.length, 2);
      expect(items.map((e) => e['amount']), containsAll([50000, 25000]));
      expect(items.first['category_id'], food['id']);
      final (_, list) = await a.get('/transactions');
      expect(list['totals']['count'], 0);
      final (s2, b2) = await a.post('/ai/parse', {'text': 'x' * 301});
      expect(s2, 400);
      final (_, b3) = await a.post('/ai/parse', {'text': 'hôm qua nhận lương 15tr'});
      expect(b3['items'][0]['type'], 'income');
      expect(b3['items'][0]['amount'], 15000000);
    });

    test('AI chỉ chọn ví VND vì số tiền đọc được luôn là đồng', () async {
      final a = await Api.register();
      final (s0, usd) = await a.post('/wallets', {'name': 'Ví Đô', 'type': 'bank', 'currency': 'USD', 'exchange_rate_hundredths': 2500000});
      expect(s0, 201, reason: '$usd');
      final (_, b) = await a.post('/ai/parse', {'text': 'cà phê 25k bằng ví đô'});
      expect(b['items'][0]['amount'], 25000);
      expect(b['items'][0]['wallet_id'], isNull, reason: 'không gán 25.000 vào ví USD');
      expect(b['items'][0]['missing'], contains('wallet_id'));
      final cash = await cashWallet(a);
      final (_, b2) = await a.post('/ai/parse', {'text': 'cà phê 25k tiền mặt'});
      expect(b2['items'][0]['wallet_id'], cash['id']);
    });

    test('phân tích tạo thẻ gợi ý, lưu cache, giới hạn lượt mỗi ngày', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      for (var i = 0; i < 6; i++) {
        await addTx(a, wallet: w['id'], cat: food['id'], amount: 40000 + i * 1000,
            at: DateTime.now().subtract(Duration(minutes: i)));
      }
      var (s, b) = await a.post('/ai/insights/analyze');
      expect(s, 200, reason: '$b');
      final items = (b['items'] as List).cast<Map<String, dynamic>>();
      expect(items, isNotEmpty);
      final saving = items.firstWhere((x) => x['kind'] == 'saving');
      expect(saving['action']['type'], 'set_budget');
      (s, b) = await a.get('/ai/insights');
      expect((b['items'] as List).length, items.length);
      // Thứ tự thẻ cố định: Xu hướng, Thói quen, Tiết kiệm.
      const order = {'trend': 0, 'habit': 1, 'saving': 2};
      final kinds = (b['items'] as List).map((x) => order[x['kind']]!).toList();
      expect(kinds, [...kinds]..sort());
      (s, _) = await a.patch('/ai/insights/${saving['id']}', {'status': 'acted'});
      expect(s, 204);
      await a.post('/ai/insights/analyze');
      await a.post('/ai/insights/analyze');
      (s, b) = await a.post('/ai/insights/analyze');
      expect(s, 429);
    });
  });

  group('UC21 Đọc ảnh hóa đơn và ảnh chụp màn hình', () {
    Future<(int, dynamic)> scan(Api a, List<int> bytes) async {
      final res = await http.post(Uri.parse('$base/ai/scan'),
          headers: {if (a.access != null) 'authorization': 'Bearer ${a.access}', 'content-type': 'application/octet-stream'},
          body: bytes);
      return (res.statusCode, jsonDecode(utf8.decode(res.bodyBytes)));
    }

    test('phải đăng nhập; chỉ nhận ảnh thật, tối đa 5 MB', () async {
      final png = img.encodePng(img.Image(width: 40, height: 60));
      expect((await scan(Api(), png)).$1, 401);
      final a = await Api.register();
      var (s, b) = await scan(a, utf8.encode('đây không phải ảnh'));
      expect(s, 415);
      expect(b['error']['code'], 'unsupported_type');
      (s, b) = await scan(a, Uint8List(5 * 1024 * 1024 + 1));
      expect(s, 413);
    });

    test('máy chủ chưa có AI: báo rõ để người dùng nhập tay, không trừ lượt', () async {
      final a = await Api.register();
      final png = img.encodePng(img.Image(width: 40, height: 60));
      for (var i = 0; i < 2; i++) {
        final (s, b) = await scan(a, png);
        expect(s, 503, reason: '$b');
        expect(b['error']['code'], 'ai_unavailable');
        expect(b['error']['message'], contains('nhập tay'));
      }
    });
  });

  group('UC20 Hỏi AI về chi tiêu', () {
    Future<String> ask(Api a, String q) async {
      final (s, b) = await a.post('/ai/chat', {'question': q});
      expect(s, 200, reason: '$b');
      return b['answer'] as String;
    }

    test('số liệu do server tính đúng theo kỳ, danh mục, từ khóa ghi chú, ví', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final move = await catByName(a, 'Đi lại');
      final salary = await catByName(a, 'Lương');
      final now = DateTime.now();
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 45000, note: 'Cà phê sữa', at: now);
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 120000, note: 'Ăn tối', at: now);
      await addTx(a, wallet: w['id'], cat: move['id'], amount: 300000, note: 'Đổ xăng', at: now);
      await addTx(a, wallet: w['id'], cat: salary['id'], amount: 8000000, type: 'income', at: now);

      var t = await ask(a, 'Tháng này tôi chi bao nhiêu?');
      expect(t, contains('465.000đ'));
      expect(t, contains('3 khoản'));
      t = await ask(a, 'tháng này chi bao nhiêu cho ăn uống');
      expect(t, contains('165.000đ'));
      expect(t, contains('Ăn uống'));
      t = await ask(a, 'cà phê tháng này hết bao nhiêu');
      expect(t, contains('45.000đ'));
      expect(t, contains('1 khoản'));
      t = await ask(a, 'lương tháng này');
      expect(t, contains('8.000.000đ'));
      t = await ask(a, 'Tôi tiêu nhiều nhất vào đâu?');
      expect(t.indexOf('Đi lại'), lessThan(t.indexOf('Ăn uống')), reason: t);
      t = await ask(a, 'Khoản chi lớn nhất tháng này?');
      expect(t.split('\n')[1], contains('300.000đ'));
      t = await ask(a, 'Số dư các ví');
      expect(t, contains('Tiền mặt'));
      expect(t, contains('7.535.000đ'));
      t = await ask(a, 'tháng này tôi dư bao nhiêu');
      expect(t, allOf(contains('8.000.000đ'), contains('465.000đ'), contains('còn dư 7.535.000đ')));
      t = await ask(a, 'ví tiền mặt còn bao nhiêu');
      expect(t, contains('Ví Tiền mặt hiện còn 7.535.000đ'));
      t = await ask(a, 'tháng này t chi tiêu vào những ngày nào');
      expect(t, allOf(contains('vào 1/'), contains('465.000đ (3 khoản)')));
      t = await ask(a, 'liệt kê các giao dịch tháng này');
      expect(t, allOf(contains('3 khoản chi'), contains('Cà phê sữa'), contains('Đổ xăng'), contains('Ăn tối')));
      t = await ask(a, 'hôm nay');
      expect(t, contains('465.000đ'), reason: 'chỉ nói kỳ thì hiểu là hỏi tổng chi');
      t = await ask(a, 'Ngân sách còn bao nhiêu?');
      expect(t, contains('chưa đặt ngân sách'));
      t = await ask(a, 't da tieu nhung gi trong 20 ngay qua');
      expect(t, contains('20 ngày qua'));
      expect(t, contains('Khoản lớn nhất'));
      t = await ask(a, 'năm ngoái chi bao nhiêu');
      expect(t, contains('bắt đầu ghi khoản chi từ ngày'), reason: 'kỳ trống thì gợi ý, không trả lời cụt');
    });

    test('hỏi tiếp theo ngữ cảnh: "còn tháng trước thì sao?" giữ danh mục của câu trước', () async {
      final a = await Api.register();
      final food = await catByName(a, 'Ăn uống');
      final w = await cashWallet(a);
      final now = DateTime.now();
      final lastMonth = DateTime(now.year, now.month - 1, 10, 12);
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 70000, at: now);
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 230000, at: lastMonth);
      await addTx(a, wallet: w['id'], cat: (await catByName(a, 'Đi lại'))['id'], amount: 500000, at: lastMonth);
      var (s, b) = await a.post('/ai/chat', {'question': 'tháng này chi bao nhiêu cho ăn uống'});
      expect(b['answer'], contains('70.000đ'));
      (s, b) = await a.post('/ai/chat', {'question': 'còn tháng trước thì sao?', 'context': b['context']});
      expect(s, 200);
      expect(b['answer'], contains('230.000đ'), reason: 'chỉ tính Ăn uống, không gộp Đi lại');
      expect(b['answer'], contains('Ăn uống'));
      (s, b) = await a.post('/ai/chat', {'question': 'còn tháng trước thì sao?', 'context': {'intent': 'spend_total', 'category_id': uid()}});
      expect(s, 200);
      expect(b['answer'], contains('730.000đ'), reason: 'danh mục lạ trong ngữ cảnh bị bỏ qua');
    });

    test('câu không hiểu thì nói rõ; câu quá dài bị từ chối; đếm lượt hỏi', () async {
      final a = await Api.register();
      var (s, b) = await a.post('/ai/chat', {'question': 'thời tiết hôm nay thế nào'});
      expect(s, 200);
      expect(b['intent'], 'unknown');
      expect(b['answer'], contains('chưa hiểu'));
      final r1 = b['remaining_today'] as int;
      (s, b) = await a.post('/ai/chat', {'question': 'Tháng này tôi chi bao nhiêu?'});
      expect(b['remaining_today'], r1 - 1);
      (s, b) = await a.post('/ai/chat', {'question': 'x' * 301});
      expect(s, 400);
      (s, b) = await a.post('/ai/chat', {'question': '   '});
      expect(s, 400);
    });

    test('chỉ tính dữ liệu của chính người hỏi', () async {
      final a = await Api.register();
      final b = await Api.register();
      await addTx(a, wallet: (await cashWallet(a))['id'], cat: (await catByName(a, 'Ăn uống'))['id'], amount: 999000);
      expect(await ask(b, 'Tháng này tôi chi bao nhiêu?'), contains('chưa có khoản chi'));
      final (s, _) = await Api().post('/ai/chat', {'question': 'Tháng này tôi chi bao nhiêu?'});
      expect(s, 401);
    });
  });

  group('6.2 Phân tích khi chưa có khoản chi', () {
    test('chưa có khoản chi trong tháng: báo chưa đủ dữ liệu, không trừ lượt', () async {
      final a = await Api.register();
      var (s, b) = await a.get('/ai/insights');
      final before = b['manual_remaining_today'];
      (s, b) = await a.post('/ai/insights/analyze');
      expect(s, 400);
      expect(b['error']['code'], 'not_enough_data');
      (s, b) = await a.get('/ai/insights');
      expect(b['manual_remaining_today'], before);
      expect(b['items'], isEmpty);
    });
  });

  group('7.1 Báo cáo', () {
    test('tổng quan, theo danh mục (gộp <3%), xu hướng', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final food = await catByName(a, 'Ăn uống');
      final car = await catByName(a, 'Đi lại');
      final book = await catByName(a, 'Học tập');
      await addTx(a, wallet: w['id'], cat: food['id'], amount: 1000000);
      await addTx(a, wallet: w['id'], cat: car['id'], amount: 500000);
      await addTx(a, wallet: w['id'], cat: book['id'], amount: 10000);
      var (s, b) = await a.get('/reports/overview');
      expect(s, 200, reason: '$b');
      expect(b['month']['expense'], 1510000);
      expect((b['recent_transactions'] as List).length, 3);
      (s, b) = await a.get('/reports/categories?period=month&type=expense');
      expect(b['total'], 1510000);
      expect((b['items'] as List).length, 2);
      expect(b['other']['amount'], 10000);
      // Khoảng ngày của báo cáo danh mục khớp với báo cáo tổng hợp (ngày cuối tính cả ngày đó).
      final (_, sum) = await a.get('/reports/summary?period=month');
      expect([b['from'], b['to']], [sum['from'], sum['to']]);
      (s, b) = await a.get('/reports/categories?period=month&offset=-1&type=expense');
      final (_, prevSum) = await a.get('/reports/summary?period=month&offset=-1');
      expect([b['from'], b['to']], [prevSum['from'], prevSum['to']]);
      (s, b) = await a.get('/reports/trend?period=month&group=day');
      expect(s, 200);
      expect((b['items'] as List).fold<int>(0, (x, e) => x + (e['expense'] as int)), 1510000);
      // Theo tuần: mốc đầu ghi ngày đầu tháng (không phải thứ Hai của tuần trước đó), các mốc sau là thứ Hai.
      (s, b) = await a.get('/reports/trend?period=year&group=week');
      final weeks = (b['items'] as List).map((e) => DateTime.parse(e['date'] as String)).toList();
      expect(weeks.first.month == 1 && weeks.first.day == 1, true, reason: '${weeks.first}');
      expect(weeks.skip(1).every((d) => d.weekday == DateTime.monday), true);
      expect((b['items'] as List).fold<int>(0, (x, e) => x + (e['expense'] as int)), 1510000);
      (s, b) = await a.get('/reports/summary?period=month&offset=-1');
      expect(b['expense'], 0);
      (s, b) = await a.get('/reports/summary?period=custom&from=2026-01-01&to=2026-12-31');
      expect(s, 200);
      (s, b) = await a.get('/reports/summary?period=custom&from=abc&to=2026-12-31');
      expect(s, 400);
    });
  });

  group('Mục 10 & 11: Ví đa tiền tệ, tỷ giá và Chuyển tiền giữa các ví', () {
    test('tạo ví USD, khóa tiền tệ khi đã có giao dịch, chuyển tiền khác tiền tệ cập nhật đúng 2 ví & không tính vào Thu/Chi/Báo cáo/Ngân sách',
        () async {
      final a = await Api.register();
      final cash = await cashWallet(a);
      await a.post('/wallets/${cash['id']}/adjust', {'balance': 2000000});
      await a.post('/budgets', {'name': 'NS tháng', 'amount_limit': 1000000, 'period': 'month'});

      // Tạo ví USD với tỷ giá 1 USD = 25.000₫ -> rate_hundredths = 2.500.000, tắt tính vào tổng tài sản
      var (s, usdW) = await a.post('/wallets', {
        'name': 'Tài khoản USD',
        'type': 'bank',
        'currency': 'USD',
        'exchange_rate_hundredths': 2500000,
        'note': 'Quỹ ngoại tệ',
        'include_in_total': false,
      });
      expect(s, 201, reason: '$usdW');
      final usdId = usdW['id'] as String;

      // Chuyển 500.000₫ từ Tiền mặt sang Tài khoản USD, nhận 20,00 USD (2000 cents)
      var (ts, tr) = await a.post('/transfers', {
        'from_wallet_id': cash['id'],
        'to_wallet_id': usdId,
        'amount': 500000,
        'to_amount': 2000,
        'note': 'Đổi USD',
      });
      expect(ts, 201, reason: '$tr');
      final trId = tr['id'] as String;

      // Ví đã có giao dịch chuyển tiền -> không cho đổi đơn vị tiền tệ và không cho xóa
      var (ps, pb) = await a.patch('/wallets/$usdId', {'currency': 'EUR', 'exchange_rate_hundredths': 2700000});
      expect([ps, pb['error']['code']], [409, 'currency_locked']);
      expect((await a.delete('/wallets/$usdId')).$1, 409);

      // Kiểm tra số dư 2 ví và tổng số dư (Tài khoản USD đang tắt include_in_total -> tổng còn 1.500.000₫)
      var (_, wList) = await a.get('/wallets');
      final wItems = (wList['items'] as List).cast<Map<String, dynamic>>();
      expect(wItems.firstWhere((w) => w['id'] == cash['id'])['balance'], 1500000);
      expect(wItems.firstWhere((w) => w['id'] == usdId)['balance'], 2000);
      expect(wList['total_balance'], 1500000);

      // Chuyển tiền KHÔNG lọt vào Thu/Chi/Chênh lệch/Báo cáo/Ngân sách
      final (_, ov) = await a.get('/reports/overview');
      expect(ov['month']['income'], 0);
      expect(ov['month']['expense'], 0);
      expect(ov['month']['net'], 0);
      expect(ov['main_budget']['spent'], 0);
      final (_, catRep) = await a.get('/reports/categories?period=month&type=expense');
      expect(catRep['total'], 0);

      // Sửa giao dịch chuyển tiền thành 750.000₫ -> 30,00 USD (3000 cents)
      (ts, tr) = await a.patch('/transfers/$trId', {'amount': 750000, 'to_amount': 3000});
      expect(ts, 200);
      (_, wList) = await a.get('/wallets');
      final wItems2 = (wList['items'] as List).cast<Map<String, dynamic>>();
      expect(wItems2.firstWhere((w) => w['id'] == cash['id'])['balance'], 1250000);
      expect(wItems2.firstWhere((w) => w['id'] == usdId)['balance'], 3000);

      // Xóa giao dịch chuyển tiền -> hoàn lại cả 2 đầu
      (ts, _) = await a.delete('/transfers/$trId');
      expect(ts, 200);
      (_, wList) = await a.get('/wallets');
      final wItems3 = (wList['items'] as List).cast<Map<String, dynamic>>();
      expect(wItems3.firstWhere((w) => w['id'] == cash['id'])['balance'], 2000000);
      expect(wItems3.firstWhere((w) => w['id'] == usdId)['balance'], 0);
    });
  });

  group('Phần B & A: Xác thực PIN máy chủ, khóa lũy tiến, Quên PIN qua email mô phỏng & Sổ cái đồng ý', () {
    test('chặn truy cập API dữ liệu khi mới đúng mật khẩu chưa nhập PIN; không cho gọi đè pin/setup khi đã có PIN', () async {
      final email = 'pin_guard_${DateTime.now().microsecondsSinceEpoch}@example.com';
      await Api.register(email, null, '246810');

      // Đăng nhập bước 1 (mật khẩu đúng) -> chỉ nhận pin_ticket
      final loginClient = Api();
      final (ls, lb) = await loginClient.post('/auth/login', {'identifier': email, 'password': 'matkhau123'});
      expect(ls, 200);
      expect(lb['pin_status'], 'required');
      expect(lb['access_token'], isNull);

      // Cố dùng pin_ticket gọi thẳng /wallets hoặc /me -> bị chặn 403 pin_required
      loginClient.access = lb['pin_ticket'] as String;
      final (ws, wb) = await loginClient.get('/wallets');
      expect([ws, wb['error']['code']], [403, 'pin_required']);
      final (ms, mb) = await loginClient.get('/me');
      expect([ms, mb['error']['code']], [403, 'pin_required']);

      // Tài khoản đã có PIN không bao giờ được ghi đè qua /auth/pin/setup -> 409 pin_already_set
      final (ss, sb) = await loginClient.post('/auth/pin/setup', {'pin': '135790'});
      expect([ss, sb['error']['code']], [409, 'pin_already_set']);

      // Nhập đúng PIN ở bước 2 -> mới nhận access_token và đọc được /wallets
      final (vs, vb) = await loginClient.post('/auth/pin/verify', {'pin': '246810'});
      expect(vs, 200);
      expect(vb['access_token'], isA<String>());
      loginClient.access = vb['access_token'] as String;
      expect((await loginClient.get('/wallets')).$1, 200);
    });

    test('chống dò PIN lũy tiến bền vững (lần 5 khóa 30s) và Quên PIN bắt buộc xác minh mã OTP email mô phỏng', () async {
      final email = 'pin_lock_${DateTime.now().microsecondsSinceEpoch}@example.com';
      await Api.register(email, null, '246810');

      final c1 = Api();
      final (_, lb) = await c1.post('/auth/login', {'identifier': email, 'password': 'matkhau123'});
      c1.access = lb['pin_ticket'] as String;

      // Sai 4 lần đầu -> 401 invalid_pin với số lượt còn lại giảm dần 4, 3, 2, 1
      for (var i = 1; i <= 4; i++) {
        final (s, b) = await c1.post('/auth/pin/verify', {'pin': '999999'});
        expect([s, b['error']['code']], [401, 'invalid_pin']);
        expect(b['error']['details']['remaining_before_lock'], 5 - i);
      }

      // Lần sai thứ 5 -> 429 pin_locked trong 30 giây, không mất khi đăng nhập lại từ thiết bị khác
      final (s5, b5) = await c1.post('/auth/pin/verify', {'pin': '999999'});
      expect([s5, b5['error']['code']], [429, 'pin_locked']);
      expect(b5['error']['details']['retry_after_seconds'], 30);

      // Đăng nhập lại từ phiên mới vẫn thấy đang bị khóa bền vững trên máy chủ
      final c2 = Api();
      final (_, lb2) = await c2.post('/auth/login', {'identifier': email, 'password': 'matkhau123'});
      expect((lb2['pin_locked_seconds'] as int) > 0, true);
      c2.access = lb2['pin_ticket'] as String;
      final (sLocked, _) = await c2.post('/auth/pin/verify', {'pin': '246810'});
      expect(sLocked, 429, reason: 'đang trong thời gian khóa 30s thì đúng PIN cũng phải chờ');

      // Quên mã PIN: gửi mã OTP mô phỏng -> không trả OTP trong HTTP response -> đọc hộp thư mô phỏng -> xác minh -> đặt PIN mới
      final (fs, fb) = await c2.post('/auth/pin/forgot/request', {});
      expect(fs, 200, reason: '$fb');
      expect(fb['delivery'], 'simulated');
      expect(fb.containsKey('code'), false, reason: 'không lộ mã OTP trong phản hồi HTTP');

      final mailbox = await File('./storage/simulated_mailbox.log').readAsString();
      final blocks = mailbox.split('[HỘP THƯ MÔ PHỎNG HỌC THUẬT - SMARTSPEND]');
      final matchingBlock = blocks.lastWhere((blk) => blk.contains(email));
      final otpMatch = RegExp(r'Mã xác minh\s*:\s*(\d{6})').firstMatch(matchingBlock);
      expect(otpMatch, isNotNull);
      final otp = otpMatch!.group(1)!;

      // Nhập sai OTP trước -> báo lỗi
      c2.access = fb['forgot_ticket'] as String;
      final (badOtpS, _) = await c2.post('/auth/pin/forgot/verify', {'code': otp == '000000' ? '111111' : '000000'});
      expect(badOtpS, 400);

      // Nhập đúng OTP -> nhận reset_token một lần -> đặt PIN mới 135790 -> mở khóa và xóa bộ đếm sai
      final (okOtpS, okOtpB) = await c2.post('/auth/pin/forgot/verify', {'code': otp});
      expect(okOtpS, 200, reason: '$okOtpB');
      c2.access = okOtpB['reset_token'] as String;
      final (cs, cb) = await c2.post('/auth/pin/forgot/confirm', {'new_pin': '135790'});
      expect(cs, 200, reason: '$cb');
      expect(cb['access_token'], isA<String>());

      // Dùng lại reset_token cũ bị từ chối
      final (reuseS, _) = await c2.post('/auth/pin/forgot/confirm', {'new_pin': '135790'});
      expect(reuseS, 400);
    });

    test('bằng chứng đồng ý chỉ-thêm (append-only) đủ trường và công tắc tùy chọn mặc định TẮT', () async {
      final a = await Api.register();
      final (ss, st) = await a.get('/settings');
      expect(ss, 200);
      expect(st['ai_third_party_enabled'], false, reason: 'AI bên thứ ba mặc định TẮT');
      expect(st['push_notifications_enabled'], false, reason: 'Thông báo đẩy mặc định TẮT');

      // Chưa bật đồng ý thông báo đẩy thì gọi /devices bị chặn 403
      final (ds, db) = await a.post('/devices', {'push_token': 'fcm_test_token_12345', 'platform': 'android'});
      expect([ds, db['error']['code']], [403, 'push_consent_required']);

      // Ghi đồng ý rồi rút lại đồng ý AI -> tạo thêm dòng mới, không ghi đè dòng cũ
      var (cs, _) = await a.post('/consents', {
        'purpose': 'third_party_ai',
        'granted': true,
        'legal_version': '2026-11-30',
        'doc_sha256': 'sha256_ai_notice_v1',
        'app_version': '1.0.0+1',
        'locale': 'vi',
        'source': 'ai_prompt',
      });
      expect(cs, 201);
      (cs, _) = await a.post('/consents', {
        'purpose': 'third_party_ai',
        'granted': false,
        'legal_version': '2026-11-30',
        'doc_sha256': 'sha256_ai_notice_v1',
        'app_version': '1.0.0+1',
        'locale': 'vi',
        'source': 'settings',
      });
      expect(cs, 201);

      final (_, list) = await a.get('/consents');
      expect(list['active']['third_party_ai']['granted'], false);
      final aiHistory = (list['items'] as List).where((x) => x['purpose'] == 'third_party_ai').toList();
      expect(aiHistory.length, 2, reason: 'lưu lịch sử chỉ-thêm gồm cả lần bật và lần rút lại');
    });
  });
  group('Tài khoản: quên/đổi mật khẩu, đổi email/SĐT, xuất và xóa dữ liệu', () {
    /// Đọc mã 6 số mới nhất gửi tới [email] có tiêu đề chứa [subject] trong hộp thư mô phỏng.
    Future<String> mailCode(String email, String subject) async {
      final mailbox = await File('./storage/simulated_mailbox.log').readAsString();
      final blocks = mailbox
          .split('[HỘP THƯ MÔ PHỎNG HỌC THUẬT - SMARTSPEND]')
          .where((b) => b.contains('Gửi tới        : $email') && b.contains(subject));
      expect(blocks, isNotEmpty, reason: 'không thấy thư "$subject" gửi tới $email');
      return RegExp(r'Mã xác minh\s*:\s*(\d{6})').firstMatch(blocks.last)!.group(1)!;
    }

    Future<(int, dynamic)> login(String id, String pw) => Api().post('/auth/login', {'identifier': id, 'password': pw});

    test('quên mật khẩu: mã 6 số qua email, sai mã bị đếm, đặt lại xong hủy mọi phiên, vẫn phải nhập PIN', () async {
      final a = await Api.register();
      final email = a.user!['email'] as String;
      final phone = a.user!['phone'] as String;

      // Tài khoản không tồn tại: phản hồi giống hệt (có vé), nhưng vé không dùng được
      final (us, ub) = await Api().post('/auth/password/forgot/request', {'identifier': 'khongco${uid()}@example.com'});
      expect(us, 200, reason: '$ub');
      expect(ub['reset_ticket'], isA<String>());
      final ghost = Api()..access = ub['reset_ticket'] as String;
      final (gs, gb) = await ghost.post('/auth/password/forgot/confirm', {'code': '123456', 'new_password': 'matkhaumoi456'});
      expect([gs, gb['error']['code']], [400, 'code_expired']);

      // Xin mã bằng số điện thoại (dạng 09...), mã gửi tới email đăng ký và không nằm trong phản hồi HTTP
      final local = '0${phone.substring(3)}';
      final (rs, rb) = await Api().post('/auth/password/forgot/request', {'identifier': local});
      expect(rs, 200, reason: '$rb');
      expect(rb['delivery'], 'simulated', reason: 'server chạy thử chưa cấu hình Brevo');
      expect(ub['delivery'], rb['delivery'], reason: 'chế độ gửi giống nhau dù tài khoản có tồn tại hay không');
      expect(rb.toString().contains(RegExp(r'\b\d{6}\b')), false, reason: 'không lộ mã trong phản hồi');
      final code = await mailCode(email, 'đặt lại mật khẩu');
      final t = Api()..access = rb['reset_ticket'] as String;

      // Vé quên mật khẩu không dùng thay được vé chờ PIN
      final (pvs, _) = await t.post('/auth/pin/verify', {'pin': '246810'});
      expect(pvs, 401);

      // Mật khẩu mới yếu: báo lỗi, không tính là nhập sai mã
      final (ws, wb) = await t.post('/auth/password/forgot/confirm', {'code': code, 'new_password': '12345678'});
      expect([ws, wb['error']['code']], [400, 'weak_password']);
      // Sai mã: còn 4 lần
      final (bs, bb) = await t.post('/auth/password/forgot/confirm',
          {'code': code == '000000' ? '111111' : '000000', 'new_password': 'matkhaumoi456'});
      expect([bs, bb['error']['code']], [400, 'invalid_code']);
      expect(bb['error']['details']['remaining_attempts'], 4);
      // Đúng mã
      final (okS, okB) = await t.post('/auth/password/forgot/confirm', {'code': code, 'new_password': 'matkhaumoi456'});
      expect(okS, 200, reason: '$okB');

      // Dùng lại mã/vé: bị từ chối
      final (again, againB) = await t.post('/auth/password/forgot/confirm', {'code': code, 'new_password': 'matkhaumoi789'});
      expect([again, againB['error']['code']], [400, 'code_expired']);
      // Phiên cũ bị thu hồi
      final (refS, _) = await Api().post('/auth/refresh', {'refresh_token': a.refresh});
      expect(refS, 401);
      // Mật khẩu cũ hết dùng được, mật khẩu mới chỉ cho vé chờ PIN (vẫn phải nhập PIN)
      final (oldS, _) = await login(email, 'matkhau123');
      expect(oldS, 401);
      final (newS, newB) = await login(email, 'matkhaumoi456');
      expect(newS, 200, reason: '$newB');
      expect(newB['status'], 'pin_required');
      expect(newB['access_token'], isNull);
    });

    test('đăng ký thiếu xác nhận tuổi thì bị từ chối (không mặc định là đã xác nhận)', () async {
      final (s, b) = await Api().post('/auth/register', {
        'full_name': 'Thiếu tuổi',
        'email': 'tuoi${DateTime.now().microsecondsSinceEpoch}@example.com',
        'phone': Api.uniquePhone(),
        'password': 'matkhau123',
        'terms_accepted': true,
      });
      expect([s, b['error']['code']], [400, 'age_required']);
    });

    test('quên mật khẩu: sai mã 5 lần thì hủy mã', () async {
      final a = await Api.register();
      final (_, rb) = await Api().post('/auth/password/forgot/request', {'identifier': a.user!['email']});
      final code = await mailCode(a.user!['email'] as String, 'đặt lại mật khẩu');
      final t = Api()..access = rb['reset_ticket'] as String;
      final wrong = code == '000000' ? '111111' : '000000';
      for (var i = 1; i <= 4; i++) {
        final (s, _) = await t.post('/auth/password/forgot/confirm', {'code': wrong, 'new_password': 'matkhaumoi456'});
        expect(s, 400);
      }
      final (s5, b5) = await t.post('/auth/password/forgot/confirm', {'code': wrong, 'new_password': 'matkhaumoi456'});
      expect([s5, b5['error']['code']], [429, 'code_exhausted']);
      final (s6, b6) = await t.post('/auth/password/forgot/confirm', {'code': code, 'new_password': 'matkhaumoi456'});
      expect([s6, b6['error']['code']], [400, 'code_expired'], reason: 'mã đã bị hủy thì nhập đúng cũng không được');
    });

    test('đổi mật khẩu: cần mật khẩu hiện tại, giữ phiên đang dùng, hủy phiên ở máy khác', () async {
      final a = await Api.register();
      final email = a.user!['email'] as String;
      // Phiên thứ hai trên "máy khác"
      final (_, lb) = await login(email, 'matkhau123');
      final other = Api()..access = lb['pin_ticket'] as String;
      final (_, ob) = await other.post('/auth/pin/verify', {'pin': '246810'});
      final otherRefresh = ob['refresh_token'] as String;

      // Chưa đăng nhập thì không gọi được
      final (noAuth, _) = await Api().post('/auth/password/change', {'current_password': 'matkhau123', 'new_password': 'matkhaumoi456'});
      expect(noAuth, 401);
      var (s, b) = await a.post('/auth/password/change', {'current_password': 'saimatkhau1', 'new_password': 'matkhaumoi456'});
      expect([s, b['error']['code']], [400, 'invalid_current_password']);
      (s, b) = await a.post('/auth/password/change', {'current_password': 'matkhau123', 'new_password': 'matkhau123'});
      expect([s, b['error']['code']], [400, 'same_password']);
      (s, b) = await a.post('/auth/password/change', {'current_password': 'matkhau123', 'new_password': 'yeu'});
      expect([s, b['error']['code']], [400, 'weak_password']);
      (s, b) = await a.post('/auth/password/change',
          {'current_password': 'matkhau123', 'new_password': 'matkhaumoi456', 'refresh_token': a.refresh});
      expect(s, 200, reason: '$b');
      expect(b['other_sessions_revoked'], greaterThanOrEqualTo(1));

      final (keepS, _) = await Api().post('/auth/refresh', {'refresh_token': a.refresh});
      expect(keepS, 200, reason: 'phiên đang dùng được giữ lại');
      final (otherS, _) = await Api().post('/auth/refresh', {'refresh_token': otherRefresh});
      expect(otherS, 401, reason: 'phiên ở máy khác bị hủy');
      expect((await login(email, 'matkhau123')).$1, 401);
      expect((await login(email, 'matkhaumoi456')).$1, 200);
    });

    test('đổi email: xác nhận mật khẩu, mã gửi tới email mới, báo cho email cũ; đổi số điện thoại', () async {
      final a = await Api.register();
      final b2 = await Api.register();
      final oldEmail = a.user!['email'] as String;
      final newEmail = 'moi${DateTime.now().microsecondsSinceEpoch}@example.com';

      var (s, b) = await a.post('/account/email/request', {'new_email': newEmail, 'password': 'sai12345'});
      expect([s, b['error']['code']], [400, 'invalid_password']);
      (s, b) = await a.post('/account/email/request', {'new_email': b2.user!['email'], 'password': 'matkhau123'});
      expect([s, b['error']['code']], [409, 'email_taken']);
      (s, b) = await a.post('/account/email/request', {'new_email': 'khong-phai-email', 'password': 'matkhau123'});
      expect([s, b['error']['code']], [400, 'invalid_email']);
      (s, b) = await a.post('/account/email/request', {'new_email': newEmail.toUpperCase(), 'password': 'matkhau123'});
      expect(s, 200, reason: '$b');
      expect(b['masked_email'], isNot(contains(newEmail)));

      final code = await mailCode(newEmail, 'Xác minh địa chỉ email mới');
      (s, b) = await a.post('/account/email/confirm', {'code': code == '000000' ? '111111' : '000000'});
      expect([s, b['error']['code']], [400, 'invalid_code']);
      (s, b) = await a.post('/account/email/confirm', {'code': code});
      expect(s, 200, reason: '$b');
      expect(b['email'], newEmail);
      expect((await login(oldEmail, 'matkhau123')).$1, 401);
      expect((await login(newEmail, 'matkhau123')).$1, 200);
      final mailbox = await File('./storage/simulated_mailbox.log').readAsString();
      expect(mailbox.contains('Gửi tới        : $oldEmail'), true);

      // Email mới bị người khác chiếm trong lúc chờ mã: báo 409 và KHÔNG tiêu mã (hoàn tác giao dịch)
      final c3 = await Api.register();
      final contested = 'tranh${DateTime.now().microsecondsSinceEpoch}@example.com';
      (s, b) = await a.post('/account/email/request', {'new_email': contested, 'password': 'matkhau123'});
      expect(s, 200, reason: '$b');
      final codeA = await mailCode(contested, 'Xác minh địa chỉ email mới');
      (s, b) = await c3.post('/account/email/request', {'new_email': contested, 'password': 'matkhau123'});
      final codeC = await mailCode(contested, 'Xác minh địa chỉ email mới');
      (s, b) = await c3.post('/account/email/confirm', {'code': codeC});
      expect(s, 200, reason: '$b');
      (s, b) = await a.post('/account/email/confirm', {'code': codeA});
      expect([s, b['error']['code']], [409, 'email_taken']);
      (s, b) = await a.post('/account/email/confirm', {'code': codeA});
      expect([s, b['error']['code']], [409, 'email_taken'], reason: 'mã chưa bị tiêu nên lần sau vẫn báo trùng email, không báo hết hạn');
      expect(mailbox.contains('Email tài khoản đã được thay đổi'), true);

      // Đổi số điện thoại
      (s, b) = await a.patch('/account/phone', {'phone': '12345', 'password': 'matkhau123'});
      expect([s, b['error']['code']], [400, 'invalid_phone']);
      (s, b) = await a.patch('/account/phone', {'phone': b2.user!['phone'], 'password': 'matkhau123'});
      expect([s, b['error']['code']], [409, 'phone_taken']);
      final newPhone = Api.uniquePhone();
      (s, b) = await a.patch('/account/phone', {'phone': newPhone, 'password': 'sai12345'});
      expect([s, b['error']['code']], [400, 'invalid_password']);
      (s, b) = await a.patch('/account/phone', {'phone': newPhone, 'password': 'matkhau123'});
      expect(s, 200, reason: '$b');
      expect(b['phone'], '+84${newPhone.substring(1)}');
      expect((await login(newPhone, 'matkhau123')).$1, 200);
    });

    test('xuất dữ liệu: đủ các phần, không có mật khẩu/PIN/token', () async {
      final a = await Api.register();
      final w = await cashWallet(a);
      final cat = await catByName(a, 'Ăn uống');
      await addTx(a, wallet: w['id'], cat: cat['id'], amount: 45000, note: 'phở');
      final (s, b) = await a.get('/account/export');
      expect(s, 200, reason: '$b');
      expect(b['format'], 'smartspend-export');
      expect(b['profile']['email'], a.user!['email']);
      expect((b['transactions'] as List).length, 1);
      expect((b['categories'] as List).length, 12);
      expect((b['consents'] as List).length, greaterThanOrEqualTo(2));
      final text = jsonEncode(b);
      for (final secret in ['password_hash', 'pin_hash', 'token_hash', 'code_hash', 'storage_key', a.refresh!]) {
        expect(text.contains(secret), false, reason: 'bản xuất không được chứa $secret');
      }
    });

    test('xóa tài khoản: cần mật khẩu, xóa hết dữ liệu và ảnh, không đăng nhập lại được', () async {
      final a = await Api.register();
      final other = await Api.register();
      final w = await cashWallet(a);
      final cat = await catByName(a, 'Ăn uống');
      final t = await addTx(a, wallet: w['id'], cat: cat['id']);
      final up = await a.upload(t['id'], img.encodePng(img.Image(width: 20, height: 20)));
      expect(up.statusCode, 201, reason: up.body);
      final attId = jsonDecode(up.body)['id'];

      var (s, b) = await a.post('/account/delete', {'password': 'sai12345'});
      expect([s, b['error']['code']], [400, 'invalid_password']);
      // Đếm tệp ảnh trong kho cục bộ (STORAGE_DRIVER=local) trước và sau khi xóa
      int countFiles() {
        final d = Directory('./storage/attachments');
        return d.existsSync() ? d.listSync(recursive: true).whereType<File>().length : 0;
      }
      final before = countFiles();
      (s, b) = await a.post('/account/delete', {'password': 'matkhau123'});
      expect(s, 204, reason: '$b');
      expect(countFiles(), before - 1, reason: 'tệp ảnh của tài khoản bị xóa khỏi kho');

      expect((await login(a.user!['email'] as String, 'matkhau123')).$1, 401);
      final (rs, _) = await Api().post('/auth/refresh', {'refresh_token': a.refresh});
      expect(rs, 401);
      // Ảnh của tài khoản đã xóa không còn
      final (gs, _) = await other.get('/attachments/$attId');
      expect(gs, 404);
      // Tài khoản khác không bị ảnh hưởng
      final (os, ob) = await other.get('/wallets');
      expect(os, 200, reason: '$ob');
      // Email và số điện thoại được giải phóng để đăng ký lại
      final again = await Api.register(a.user!['email'] as String, '0${(a.user!['phone'] as String).substring(3)}');
      expect(again.user!['email'], a.user!['email']);
    });
  });
}
