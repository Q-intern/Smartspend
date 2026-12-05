import 'package:smartspend_server/src/services/chat_service.dart';
import 'package:test/test.dart';

final cats = [
  {'id': '11111111-1111-1111-1111-111111111111', 'name': 'Ăn uống', 'type': 'expense'},
  {'id': '22222222-2222-2222-2222-222222222222', 'name': 'Đi lại', 'type': 'expense'},
  {'id': '33333333-3333-3333-3333-333333333333', 'name': 'Lương', 'type': 'income'},
];
final wallets = [
  {'id': '44444444-4444-4444-4444-444444444444', 'name': 'Tiền mặt'},
  {'id': '55555555-5555-5555-5555-555555555555', 'name': 'MoMo'},
];

Map<String, dynamic> q(String s) => ChatService.basicIntent(s, cats, wallets);

void main() {
  test('Bộ hiểu câu theo quy tắc nhận đúng ý định và kỳ', () {
    expect(q('Tháng này tôi chi bao nhiêu?'), containsPair('intent', 'spend_total'));
    expect(q('tuần trước tiêu hết bao nhiêu')['period'], 'last_week');
    expect(q('So với tháng trước thế nào?'), allOf(containsPair('intent', 'compare'), containsPair('period', 'this_month')));
    expect(q('Tôi tiêu nhiều nhất vào đâu?')['intent'], 'top_categories');
    expect(q('Khoản chi lớn nhất tuần này?'), allOf(containsPair('intent', 'top_expenses'), containsPair('period', 'this_week')));
    expect(q('trung bình mỗi ngày tôi tiêu bao nhiêu')['intent'], 'daily_average');
    expect(q('Ngân sách còn bao nhiêu?')['intent'], 'budget_status');
    expect(q('Số dư các ví')['intent'], 'wallet_balance');
    expect(q('lương tháng trước')['intent'], 'income_total');
    expect(q('thời tiết hôm nay')['intent'], 'unknown');
  });

  test('Nhận danh mục, ví và từ khóa trong câu', () {
    expect((q('tháng này chi bao nhiêu cho ăn uống')['category'] as Map)['name'], 'Ăn uống');
    expect((q('tuần này tiêu bao nhiêu từ ví momo')['wallet'] as Map)['name'], 'MoMo');
    final k = q('cà phê tháng này hết bao nhiêu');
    expect(k['keyword'], 'ca phe');
    expect(k['intent'], 'spend_total');
  });

  test('Kết quả AI lạ bị loại bỏ, không tin AI', () {
    final r = ChatService.sanitize({
      'intent': 'drop_table',
      'period': 'next_century',
      'category': 'Danh mục không có',
      'wallet': 'Ví của người khác',
      'keyword': "'; DELETE FROM users; --",
    }, cats, wallets);
    expect(r['intent'], 'unknown');
    expect(r['period'], 'this_month');
    expect(r['category'], isNull);
    expect(r['wallet'], isNull);
    expect(r['keyword'], isNull);
    final ok = ChatService.sanitize({'intent': 'spend_total', 'period': 'last_month', 'category': 'lương'}, cats, wallets);
    expect(ok['intent'], 'income_total', reason: 'danh mục thu thì đổi sang tổng thu');
    expect((ok['category'] as Map)['name'], 'Lương');
  });

  test('Khoảng thời gian và kỳ so sánh', () {
    final now = DateTime.utc(2026, 12, 6, 15, 30); // Chủ Nhật
    var r = ChatService.range('this_month', now);
    expect(r.s, DateTime.utc(2026, 12, 1));
    expect(r.e, DateTime.utc(2027, 1, 1));
    expect(r.ps, DateTime.utc(2026, 11, 1));
    expect(r.pe, DateTime.utc(2026, 11, 6, 15, 30), reason: 'kỳ chưa hết thì so với cùng số ngày của kỳ trước');
    expect(r.ongoing, isTrue);
    r = ChatService.range('last_month', now);
    expect(r.s, DateTime.utc(2026, 11, 1));
    expect(r.pe, DateTime.utc(2026, 11, 1));
    expect(r.ongoing, isFalse);
    r = ChatService.range('this_week', now);
    expect(r.s, DateTime.utc(2026, 11, 30), reason: 'tuần bắt đầu từ thứ Hai');
    r = ChatService.range('this_month', DateTime.utc(2027, 1, 15));
    expect(r.ps, DateTime.utc(2026, 12, 1), reason: 'qua năm mới vẫn lùi đúng tháng');
    expect(ChatService.pct(12.0), '12%');
    expect(ChatService.pct(459.14), '459,1%');
  });
}
