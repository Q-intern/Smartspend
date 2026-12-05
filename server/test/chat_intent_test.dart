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

  test('Kỳ tùy ý "N ngày/tuần/tháng qua", câu không dấu, hỏi "những gì"', () {
    final a = q('t da tieu nhung gi trong 20 ngay qua');
    expect(a, allOf(containsPair('intent', 'top_categories'), containsPair('period', 'last_n_days'), containsPair('days', 20)));
    expect(q('2 tuần gần đây tôi chi bao nhiêu'), allOf(containsPair('period', 'last_n_days'), containsPair('days', 14)));
    expect(q('3 tháng qua tiêu bao nhiêu')['days'], 90);
    expect(q('năm ngoái chi bao nhiêu')['period'], 'last_year');
    expect(q('mấy ngày gần đây mua gì'), allOf(containsPair('intent', 'top_categories'), containsPair('period', 'last_7_days')));
    expect(q('999 ngày qua chi bao nhiêu')['period'], 'this_month', reason: 'quá 366 ngày thì bỏ');
    final r = ChatService.range('last_n_days', DateTime.utc(2026, 12, 6, 10), days: 20);
    expect(r.s, DateTime.utc(2026, 11, 17));
    expect(r.e, DateTime.utc(2026, 12, 7));
    expect(r.label, '20 ngày qua');
    expect(ChatService.sanitize({'intent': 'spend_total', 'period': 'last_n_days', 'days': 5000}, cats, wallets)['period'], 'last_30_days');
  });

  test('Hiểu câu hỏi nối tiếp theo ngữ cảnh câu trước', () {
    Map<String, dynamic> follow(String text, Map<String, dynamic> prev) =>
        ChatService.mergeContext(q(text), ChatService.sanitizeContext(ChatService.contextOf(prev), cats, wallets));
    final first = q('tháng này chi bao nhiêu cho ăn uống');
    var r = follow('còn tháng trước thì sao?', first);
    expect(r, allOf(containsPair('intent', 'spend_total'), containsPair('period', 'last_month')));
    expect((r['category'] as Map)['name'], 'Ăn uống', reason: 'giữ danh mục của câu trước');
    r = follow('vậy đi lại thì sao', r);
    expect((r['category'] as Map)['name'], 'Đi lại');
    expect(r['period'], 'last_month', reason: 'giữ kỳ của câu trước');
    r = follow('so với tháng trước nữa thế nào', first);
    expect(r['intent'], 'compare');
    expect((r['category'] as Map)['name'], 'Ăn uống');
    expect(follow('thời tiết thế nào', first)['intent'], 'unknown', reason: 'câu lạ không bị ghép vào câu trước');
    r = follow('Số dư các ví', first);
    expect(r['intent'], 'wallet_balance');
    r = follow('tuần trước tiêu bao nhiêu', first);
    expect(r['category'], isNull, reason: 'câu hỏi mới hoàn toàn thì không mang bộ lọc cũ');
    expect(ChatService.sanitizeContext({'intent': 'spend_total', 'category_id': 'id-cua-nguoi-khac'}, cats, wallets)!['category'], isNull,
        reason: 'ngữ cảnh chỉ nhận danh mục của chính người dùng');
    expect(ChatService.sanitizeContext({'intent': 'drop'}, cats, wallets), isNull);
  });

  test('Tháng, năm cụ thể; hỏi tiếp "thế tháng 10 thì sao"', () {
    expect(q('tháng 10 tiêu bao nhiêu'), allOf(containsPair('period', 'month'), containsPair('month', 10)));
    final y = q('tháng 3/2025 chi bao nhiêu');
    expect(y, allOf(containsPair('month', 3), containsPair('year', 2025)));
    expect(q('tháng 3 năm 2025 chi bao nhiêu')['year'], 2025);
    expect(q('năm 2025 tiêu bao nhiêu'), allOf(containsPair('period', 'year'), containsPair('year', 2025)));
    expect(q('3 tháng qua tiêu bao nhiêu')['period'], 'last_n_days', reason: 'không nhầm với tháng 3');
    expect(q('tháng 13 tiêu bao nhiêu')['period'], 'this_month');
    final first = q('thang nay t tieu nhung gi r');
    final r = ChatService.mergeContext(q('the thang 10 thi sao'), ChatService.sanitizeContext(ChatService.contextOf(first), cats, wallets));
    expect(r, allOf(containsPair('intent', 'top_categories'), containsPair('period', 'month'), containsPair('month', 10)));
    final now = DateTime.utc(2026, 2, 6);
    expect(ChatService.range('month', now, month: 10).s, DateTime.utc(2025, 10, 1), reason: 'tháng 10 hỏi vào tháng 2 là năm trước');
    expect(ChatService.range('month', now, month: 1).s, DateTime.utc(2026, 1, 1));
    expect(ChatService.range('month', DateTime.utc(2026, 12, 6), month: 10).label, 'Tháng 10/2026');
    expect(ChatService.sanitize({'intent': 'spend_total', 'period': 'month', 'month': 99}, cats, wallets)['period'], 'this_month');
  });

  test('Thu trừ chi, số dư một ví, "nhiều hơn tháng trước"', () {
    for (final t in ['tôi có tiết kiệm được không', 'tháng này dư bao nhiêu', 'tháng này lời hay lỗ']) {
      expect(q(t)['intent'], 'net', reason: t);
    }
    final w = q('ví momo còn bao nhiêu');
    expect(w['intent'], 'wallet_balance');
    expect((w['wallet'] as Map)['name'], 'MoMo');
    expect(q('chi tiêu tháng này nhiều hơn tháng trước không'), allOf(containsPair('intent', 'compare'), containsPair('period', 'this_month')));
    expect(q('hôm nay'), allOf(containsPair('period', 'today'), containsPair('onlyPeriod', true)));
    expect(q('còn tháng 10 thì sao?')['onlyPeriod'], isTrue);
    expect(q('thời tiết hôm nay thế nào')['onlyPeriod'], isFalse);
  });

  test('Hỏi theo ngày', () {
    for (final t in ['thang 10 t chi tieu vao nhung ngay nao', 'ngày nào tuần này tiêu nhiều nhất', 'chi tiêu từng ngày tháng này']) {
      expect(q(t)['intent'], 'by_day', reason: t);
    }
    expect(q('thang 10 t chi tieu vao nhung ngay nao')['month'], 10);
    expect(q('trung bình mỗi ngày tiêu bao nhiêu')['intent'], 'daily_average');
  });

  test('Liệt kê giao dịch; "9 khoản đó là gì" nối với câu trước', () {
    for (final t in ['chi tieu CAC giao dich', 'liệt kê các khoản chi tháng này', 'chi tiết các khoản ăn uống']) {
      expect(q(t)['intent'], 'list_transactions', reason: t);
    }
    expect(q('khoản nào tốn nhất tháng này')['intent'], 'top_expenses');
    final prev = q('tháng 10 tôi chi bao nhiêu');
    final r = ChatService.mergeContext(q('9 khoan do la gi'), ChatService.sanitizeContext(ChatService.contextOf(prev), cats, wallets));
    expect(r, allOf(containsPair('intent', 'list_transactions'), containsPair('period', 'month'), containsPair('month', 10)));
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
