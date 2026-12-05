import 'dart:convert';
import 'dart:io';

import 'package:smartspend_server/src/services/ai_service.dart';
import 'package:smartspend_server/src/services/gemini_client.dart';
import 'package:test/test.dart';

/// UC21 Đọc ảnh hóa đơn và ảnh chụp màn hình: kiểm tra khung kết quả AI (không cần CSDL)
/// và việc gửi ảnh kèm yêu cầu tới Gemini.
void main() {
  group('Kiểm tra kết quả AI đọc ảnh', () {
    test('hóa đơn nhiều khoản: gắn tên cửa hàng, ngày giờ trên ảnh; tổng khớp thì không cảnh báo', () {
      final r = AiService.normalizeScan({
        'kind': 'receipt',
        'merchant': 'WinMart',
        'total': 350000,
        'date': '2026-12-05',
        'time': '18:30',
        'items': [
          {'type': 'expense', 'amount': 200000, 'category': 'Ăn uống', 'note': 'Thịt, rau'},
          {'type': 'expense', 'amount': 150000, 'category': 'Mua sắm', 'note': 'Nước rửa bát'},
        ],
      });
      expect(r.kind, 'receipt');
      expect(r.items.length, 2);
      expect(r.items.first['note'], 'WinMart - Thịt, rau');
      expect(r.items.first['date'], '2026-12-05');
      expect(r.items.first['time'], '18:30');
      expect(r.warnings, isEmpty);
    });

    test('tổng các khoản lệch tổng trên ảnh: cảnh báo; thiếu số tiền: nhắc điền', () {
      final r = AiService.normalizeScan({
        'kind': 'receipt',
        'merchant': null,
        'total': 350000,
        'items': [
          {'type': 'expense', 'amount': 200000, 'note': 'Đồ ăn'},
          {'type': 'expense', 'amount': null, 'note': 'Khác'},
        ],
      });
      expect(r.warnings.join(' '), contains('lệch'));
      expect(r.warnings.join(' '), contains('350.000đ'));
      expect(r.warnings.join(' '), contains('không đọc rõ số tiền'));
    });

    test('ảnh không phải giao dịch, kiểu lạ, quá nhiều khoản, số tiền vô lý', () {
      var r = AiService.normalizeScan({'kind': 'other', 'items': [{'type': 'expense', 'amount': 1, 'note': 'x'}]});
      expect(r.items, isEmpty);
      expect(r.warnings.single, contains('Không thấy'));
      r = AiService.normalizeScan({'kind': 'hack', 'items': []});
      expect(r.kind, 'other');
      r = AiService.normalizeScan({
        'kind': 'receipt',
        'total': -5,
        'merchant': 'A' * 200,
        'items': [for (var i = 0; i < 20; i++) {'type': 'expense', 'amount': 1000, 'note': 'món $i'}],
      });
      expect(r.items.length, AiService.maxScanItems);
      expect(r.total, isNull);
      expect(r.merchant!.length, 60);
    });

    test('chuyển khoản một khoản: ghi chú đã có tên người nhận thì không lặp lại', () {
      final r = AiService.normalizeScan({
        'kind': 'payment',
        'merchant': 'MoMo',
        'total': 45000,
        'items': [
          {'type': 'expense', 'amount': 45000, 'category': 'Ăn uống', 'wallet': 'MoMo', 'note': 'MoMo - Trà sữa'},
        ],
      });
      expect(r.items.single['note'], 'MoMo - Trà sữa');
      expect(r.warnings, isEmpty);
    });

    test('định dạng tiền trong cảnh báo', () {
      expect(AiService.fmtVnd(1234567), '1.234.567đ');
      expect(AiService.fmtVnd(500), '500đ');
    });
  });

  test('Gửi ảnh kèm yêu cầu dạng inline_data JPEG (không gửi ảnh thì không có phần này)', () async {
    final bodies = <Map>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      bodies.add(jsonDecode(await utf8.decodeStream(req)) as Map);
      req.response.write('{"candidates":[{"content":{"parts":[{"text":"{\\"kind\\":\\"other\\",\\"items\\":[]}"}]}}]}');
      await req.response.close();
    });
    final g = GeminiClient('AQ.test', 'm', baseUrl: 'http://127.0.0.1:${server.port}');
    final out = await g.generateJson(
        systemInstruction: 'x', input: {'today': '2026-12-06'}, schema: {'type': 'OBJECT'}, jpegImage: [0xFF, 0xD8, 0xFF, 1, 2]);
    expect(out, {'kind': 'other', 'items': []});
    final parts = ((bodies.last['contents'] as List).first as Map)['parts'] as List;
    expect(parts.length, 2);
    expect((parts.first as Map)['inline_data'], {'mime_type': 'image/jpeg', 'data': base64Encode([0xFF, 0xD8, 0xFF, 1, 2])});
    expect(jsonDecode((parts.last as Map)['text'] as String), {'today': '2026-12-06'});

    await g.generateJson(systemInstruction: 'x', input: {'q': 1}, schema: {'type': 'OBJECT'});
    expect(((bodies.last['contents'] as List).first as Map)['parts'], hasLength(1));
    await server.close(force: true);
  });
}
