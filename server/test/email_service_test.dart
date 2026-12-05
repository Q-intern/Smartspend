import 'dart:convert';
import 'dart:io';

import 'package:smartspend_server/src/core/config.dart';
import 'package:smartspend_server/src/services/email_service.dart';
import 'package:test/test.dart';

Config _config({String scriptUrl = '', String secret = '', String mailbox = ''}) => Config(
      port: 0,
      dbHost: 'localhost',
      dbPort: 5432,
      dbName: 'x',
      dbUser: 'x',
      dbPassword: 'x',
      dbSsl: false,
      jwtSecret: '0123456789abcdef0123456789abcdef',
      accessTtl: const Duration(minutes: 20),
      refreshTtl: const Duration(days: 30),
      storageDriver: 'local',
      uploadDir: './storage/attachments',
      supabaseUrl: '',
      supabaseKey: '',
      supabaseBucket: 'attachments',
      geminiApiKey: '',
      geminiModel: 'x',
      aiParsePerDay: 1,
      aiAnalyzePerDay: 1,
      aiPhrasePerDay: 1,
      fcmServiceAccount: '',
      enableScheduler: false,
      registerPerHour: 5,
      loginPer15Min: 30,
      requestsPerMinute: 120,
      trustProxy: false,
      gmailScriptUrl: scriptUrl,
      gmailScriptSecret: secret,
      simulatedMailboxPath: mailbox,
    );

/// Máy chủ giả lập Google Apps Script: POST /exec xử lý rồi trả 302 sang /echo, GET /echo trả kết quả JSON.
Future<(HttpServer, List<Map<String, dynamic>>)> _fakeAppsScript(String secret) async {
  final received = <Map<String, dynamic>>[];
  Map<String, dynamic> last = {};
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    if (req.method == 'POST' && req.uri.path == '/exec') {
      final d = jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
      received.add(d);
      last = d['secret'] == secret ? {'ok': true, 'remaining': 99} : {'ok': false, 'error': 'sai_secret'};
      req.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', 'http://127.0.0.1:${server.port}/echo?k=1');
    } else if (req.method == 'GET' && req.uri.path == '/echo') {
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(last));
    } else {
      req.response.statusCode = 404;
    }
    await req.response.close();
  });
  return (server, received);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('mail'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('Gửi qua Gmail Apps Script: theo chuyển hướng 302 để đọc kết quả, không ghi hộp thư mô phỏng', () async {
    final (server, received) = await _fakeAppsScript('bi-mat');
    final mailbox = '${tmp.path}/mailbox.log';
    final svc = EmailService(_config(
        scriptUrl: 'http://127.0.0.1:${server.port}/exec', secret: 'bi-mat', mailbox: mailbox));
    expect(svc.isRealEmailConfigured, isTrue);
    final r = await svc.sendPasswordResetCode(toEmail: 'a@b.vn', code: '123456');
    expect(r, 'email');
    expect(received, hasLength(1));
    expect(received.single['to'], 'a@b.vn');
    expect(received.single['body'], contains('123456'));
    expect(File(mailbox).existsSync(), isFalse);
    await server.close(force: true);
  });

  test('Sai secret: script từ chối, server quay về hộp thư mô phỏng', () async {
    final (server, _) = await _fakeAppsScript('bi-mat');
    final mailbox = '${tmp.path}/mailbox.log';
    final svc = EmailService(_config(
        scriptUrl: 'http://127.0.0.1:${server.port}/exec', secret: 'sai', mailbox: mailbox));
    final r = await svc.sendPasswordResetCode(toEmail: 'a@b.vn', code: '654321');
    expect(r, 'simulated');
    expect(File(mailbox).readAsStringSync(), contains('654321'));
    await server.close(force: true);
  });

  test('Script không truy cập được: quay về hộp thư mô phỏng, không làm hỏng yêu cầu', () async {
    final mailbox = '${tmp.path}/mailbox.log';
    final svc = EmailService(_config(scriptUrl: 'http://127.0.0.1:1/exec', secret: 'x', mailbox: mailbox));
    expect(await svc.sendNotice(toEmail: 'a@b.vn', subject: 'Thử', text: 'nội dung'), 'simulated');
  });

  test('Chưa cấu hình gì: chế độ mô phỏng', () {
    expect(EmailService(_config()).isRealEmailConfigured, isFalse);
  });
}
