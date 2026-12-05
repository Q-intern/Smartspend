import 'dart:convert';
import 'dart:io';

import 'package:smartspend_server/src/services/gemini_client.dart';
import 'package:test/test.dart';

/// Máy chủ giả: /v1beta/... đóng vai Gemini (chặn vị trí), /exec đóng vai Apps Script (trả 302 rồi kết quả).
Future<(HttpServer, Map<String, int>)> _fake({required bool blockDirect}) async {
  final hits = {'direct': 0, 'relay': 0};
  Object? last;
  const okBody = '{"candidates":[{"content":{"parts":[{"text":"{\\"intent\\":\\"spend_total\\"}"}]}}]}';
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    if (req.uri.path.startsWith('/v1beta/')) {
      hits['direct'] = hits['direct']! + 1;
      await utf8.decodeStream(req);
      if (blockDirect) {
        req.response.statusCode = 400;
        req.response.write('{"error":{"code":400,"message":"User location is not supported for the API use.","status":"FAILED_PRECONDITION"}}');
      } else {
        req.response.write(okBody);
      }
    } else if (req.uri.path == '/exec') {
      hits['relay'] = hits['relay']! + 1;
      final d = jsonDecode(await utf8.decodeStream(req)) as Map;
      last = d['secret'] == 's' && d['action'] == 'gemini' && d['key'] == 'AQ.test'
          ? {'ok': true, 'status': 200, 'body': okBody}
          : {'ok': false, 'error': 'sai_secret'};
      req.response
        ..statusCode = 302
        ..headers.set('location', 'http://127.0.0.1:${server.port}/echo');
    } else if (req.uri.path == '/echo') {
      req.response.write(jsonEncode(last));
    }
    await req.response.close();
  });
  return (server, hits);
}

void main() {
  Future<Map<String, dynamic>?> ask(GeminiClient g) =>
      g.generateJson(systemInstruction: 'x', input: {'q': 'a'}, schema: {'type': 'OBJECT'});

  test('Bị chặn vị trí: chuyển sang Apps Script và dùng đường này cho các lần sau', () async {
    final (server, hits) = await _fake(blockDirect: true);
    final base = 'http://127.0.0.1:${server.port}';
    final g = GeminiClient('AQ.test', 'gemini-3.5-flash-lite', baseUrl: base, relayUrl: '$base/exec', relaySecret: 's');
    expect(await ask(g), {'intent': 'spend_total'});
    expect(g.viaRelay, isTrue);
    expect(await ask(g), {'intent': 'spend_total'});
    expect(hits, {'direct': 1, 'relay': 2}, reason: 'lần sau đi thẳng qua script, không gọi trực tiếp nữa');
    await server.close(force: true);
  });

  test('Không bị chặn thì gọi thẳng; chưa cấu hình script thì trả null (dùng bộ quy tắc)', () async {
    final (ok, hits) = await _fake(blockDirect: false);
    final g = GeminiClient('AQ.test', 'm', baseUrl: 'http://127.0.0.1:${ok.port}', relayUrl: 'http://127.0.0.1:${ok.port}/exec', relaySecret: 's');
    expect(await ask(g), {'intent': 'spend_total'});
    expect(hits['relay'], 0);
    await ok.close(force: true);
    final (blocked, _) = await _fake(blockDirect: true);
    final g2 = GeminiClient('AQ.test', 'm', baseUrl: 'http://127.0.0.1:${blocked.port}');
    expect(await ask(g2), isNull);
    final g3 = GeminiClient('AQ.test', 'm', baseUrl: 'http://127.0.0.1:${blocked.port}', relayUrl: 'http://127.0.0.1:${blocked.port}/exec', relaySecret: 'sai');
    expect(await ask(g3), isNull, reason: 'sai khóa bí mật thì không dùng được script');
    await blocked.close(force: true);
  });
}
