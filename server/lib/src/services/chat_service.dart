import 'dart:math';

import '../core/config.dart';
import '../core/currencies.dart';
import '../core/db.dart';
import 'ai_service.dart';
import 'budget_service.dart';
import 'vn_text.dart';

/// UC20 Hỏi AI về chi tiêu của mình.
///
/// Nguyên tắc an toàn: AI (Gemini) CHỈ được chọn một "ý định" trong danh sách cố định kèm tham số
/// (kỳ, danh mục, ví, từ khóa). AI không viết SQL, không thấy giao dịch và không tự đưa ra con số.
/// Server tự tính bằng truy vấn viết sẵn rồi ghép câu trả lời theo mẫu, nên số liệu luôn đúng.
/// Chưa có khóa Gemini hoặc người dùng chưa đồng ý dùng AI bên thứ ba thì dùng bộ hiểu câu theo quy tắc.
/// Không lưu nội dung câu hỏi.
class ChatService {
  final Config config;
  final Db db;
  final AiService ai;
  ChatService(this.config, this.db, this.ai);

  static const intents = [
    'spend_total', 'income_total', 'compare', 'top_categories', 'top_expenses',
    'daily_average', 'by_day', 'list_transactions', 'budget_status', 'wallet_balance', 'net', 'unknown',
  ];
  static const periods = [
    'today', 'yesterday', 'this_week', 'last_week', 'this_month', 'last_month',
    'this_year', 'last_year', 'last_7_days', 'last_30_days', 'last_n_days', 'month', 'year',
  ];

  /// Câu hỏi mẫu hiện trên màn hình chat.
  static const suggestions = [
    'Tháng này tôi chi bao nhiêu?',
    'So với tháng trước thế nào?',
    'Tôi tiêu nhiều nhất vào đâu?',
    'Khoản chi lớn nhất tuần này?',
    'Tháng này tôi dư bao nhiêu?',
    'Ngân sách còn bao nhiêu?',
    'Số dư các ví',
  ];

  /// Từ khóa món/dịch vụ hay hỏi (bỏ dấu) -> tên hiển thị; tìm trong ghi chú giao dịch.
  static const itemKeywords = <String, List<String>>{
    'cà phê': ['ca phe', 'cafe', 'caphe', 'coffee'],
    'trà sữa': ['tra sua'],
    'phở': ['pho'],
    'bún': ['bun'],
    'bánh mì': ['banh mi'],
    'cơm': ['com'],
    'Grab': ['grab'],
    'xăng': ['xang'],
    'gửi xe': ['gui xe'],
    'Shopee': ['shopee'],
    'Netflix': ['netflix'],
    'tiền điện': ['tien dien'],
    'tiền nước': ['tien nuoc'],
    'tiền nhà': ['tien nha', 'tien tro'],
  };

  static const _instruction = '''
Bạn là bộ phân loại câu hỏi cho app quản lý chi tiêu cá nhân tiếng Việt.
Nhiệm vụ DUY NHẤT: đọc câu hỏi và trả về JSON gồm ý định và tham số. KHÔNG trả lời câu hỏi, KHÔNG tự đưa ra con số.
intent (chọn đúng một):
- spend_total: hỏi tổng tiền đã chi/tiêu
- income_total: hỏi tổng tiền đã thu/nhận/lương
- compare: so sánh chi tiêu với kỳ trước, tăng hay giảm
- top_categories: chi nhiều nhất vào danh mục nào
- top_expenses: các khoản chi lớn nhất
- daily_average: trung bình mỗi ngày tiêu bao nhiêu
- by_day: chi tiêu theo từng ngày, chi vào những ngày nào, ngày nào tiêu nhiều nhất
- list_transactions: liệt kê các giao dịch/khoản chi cụ thể ("các giao dịch", "những khoản đó là gì", "chi tiết các khoản")
- budget_status: ngân sách còn bao nhiêu, có vượt không
- wallet_balance: số dư ví, còn bao nhiêu tiền trong ví
- net: thu trừ chi trong kỳ, dư bao nhiêu, tiết kiệm được không, lời hay lỗ
- unknown: không thuộc các loại trên
period: today, yesterday, this_week, last_week, this_month, last_month, this_year, last_year, last_7_days, last_30_days, last_n_days (mặc định this_month).
Khi người dùng nói một tháng cụ thể ("tháng 10", "tháng 3/2025") thì period = month, month = số tháng, year = năm (không nói năm thì để 0).
Khi người dùng nói một năm cụ thể ("năm 2025") thì period = year, year = năm.
Khi người dùng nói "N ngày/tuần/tháng qua" (vd "20 ngày qua", "2 tuần gần đây") thì period = last_n_days và days = số ngày (tuần x7, tháng x30).
"tiêu những gì", "chi vào đâu", "mua gì" là top_categories.
Nếu có "previous" (tham số của câu hỏi trước) và câu mới là câu hỏi nối tiếp (vd "còn tháng trước thì sao?", "vậy ăn uống thì?",
"so với tháng trước thế nào?"), thì giữ nguyên các tham số của câu trước mà câu mới không nhắc lại, chỉ thay phần được nhắc.
Câu hỏi mới hoàn toàn thì bỏ qua "previous".
category: tên danh mục đúng y như trong danh sách được cung cấp, hoặc chuỗi rỗng.
wallet: tên ví đúng y như trong danh sách được cung cấp, hoặc chuỗi rỗng.
keyword: món/dịch vụ cụ thể người dùng nhắc tới mà không phải tên danh mục (vd "cà phê", "Grab"), tối đa 3 từ, hoặc chuỗi rỗng.
''';

  static final _schema = {
    'type': 'OBJECT',
    'properties': {
      'intent': {'type': 'STRING', 'enum': intents},
      'period': {'type': 'STRING', 'enum': periods},
      'category': {'type': 'STRING'},
      'wallet': {'type': 'STRING'},
      'keyword': {'type': 'STRING'},
      'days': {'type': 'INTEGER'},
      'month': {'type': 'INTEGER'},
      'year': {'type': 'INTEGER'},
    },
    'required': ['intent', 'period'],
  };

  Future<Map<String, dynamic>> ask(String userId, String question, {Object? context}) async {
    final remaining = await ai.consume(userId, 'chat', config.aiChatPerDay);
    final cats = await db.q(
        'SELECT id::text AS id, name, type FROM categories WHERE user_id = @u AND NOT is_hidden ORDER BY name',
        {'u': userId});
    final wallets = await db.q(
        'SELECT id::text AS id, name, currency, balance, include_in_total FROM wallets '
        'WHERE user_id = @u AND NOT is_archived ORDER BY created_at',
        {'u': userId});

    final ctx = sanitizeContext(context, cats, wallets);
    Map<String, dynamic>? q;
    var engine = 'basic';
    if (await ai.canUseThirdPartyAi(userId)) {
      final out = await ai.gemini.generateJson(
        systemInstruction: _instruction,
        input: {
          'question': question,
          'categories': cats.map((c) => c['name']).toList(),
          'wallets': wallets.map((w) => w['name']).toList(),
          if (ctx != null)
            'previous': {
              'intent': ctx['intent'],
              'period': ctx['period'],
              'days': ctx['days'],
              'month': ctx['month'],
              'year': ctx['year'],
              'category': (ctx['category'] as Map?)?['name'] ?? '',
              'wallet': (ctx['wallet'] as Map?)?['name'] ?? '',
              'keyword': ctx['keyword'] ?? '',
            },
        },
        schema: _schema,
      );
      if (out != null) {
        q = sanitize(out, cats, wallets);
        engine = 'gemini';
      }
    }
    q ??= mergeContext(basicIntent(question, cats, wallets), ctx);
    // Chỉ nói kỳ (vd "hôm nay") mà không có câu trước để nối: hiểu là hỏi tổng chi của kỳ đó.
    if (q['intent'] == 'unknown' && q['onlyPeriod'] == true) q = {...q, 'intent': 'spend_total'};
    final answer = await _answer(userId, q, wallets);
    return {
      'engine': engine,
      'intent': q['intent'],
      'period': q['period'],
      'answer': answer,
      // Câu không hiểu thì giữ ngữ cảnh cũ để câu hỏi tiếp theo vẫn nối được.
      'context': contextOf(q) ?? contextOf(ctx ?? const {'intent': 'unknown'}),
      'remaining_today': remaining,
    };
  }

  // ---------------------------------------------------------------- hiểu câu hỏi

  static Map<String, dynamic>? _findByName(List<Map<String, dynamic>> rows, Object? name) {
    if (name is! String || name.trim().isEmpty) return null;
    final f = fold(name.trim());
    for (final r in rows) {
      if (fold(r['name'] as String) == f) return r;
    }
    return null;
  }

  /// Kiểm tra lại kết quả của AI theo khuôn: giá trị lạ thì bỏ, không tin AI.
  static Map<String, dynamic> sanitize(
      Map<String, dynamic> out, List<Map<String, dynamic>> cats, List<Map<String, dynamic>> wallets) {
    var intent = intents.contains(out['intent']) ? out['intent'] as String : 'unknown';
    final period = periods.contains(out['period']) ? out['period'] as String : 'this_month';
    final cat = _findByName(cats, out['category']);
    final wal = _findByName(wallets, out['wallet']);
    String? keyword;
    final kw = out['keyword'];
    if (cat == null && kw is String) {
      final k = fold(kw.trim());
      if (RegExp(r'^[a-z0-9 ]{2,30}$').hasMatch(k) && k.split(' ').length <= 3) keyword = k;
    }
    if (cat != null && cat['type'] == 'income' && intent == 'spend_total') intent = 'income_total';
    final d = out['days'];
    final days = d is num ? d.toInt() : null;
    final okDays = days != null && days >= 1 && days <= 366;
    final mo = _okMonth(out['month']), yr = _okYear(out['year']);
    var per = period == 'last_n_days' && !okDays ? 'last_30_days' : period;
    if ((per == 'month' && mo == null) || (per == 'year' && yr == null)) per = 'this_month';
    return {
      'intent': intent,
      'period': per,
      'days': okDays ? days : null,
      'month': mo,
      'year': yr,
      'category': cat,
      'wallet': wal,
      'keyword': keyword,
    };
  }

  static int? _okMonth(Object? v) => v is num && v >= 1 && v <= 12 ? v.toInt() : null;
  static int? _okYear(Object? v) => v is num && v >= 2000 && v <= 2100 ? v.toInt() : null;

  /// Kiểm tra ngữ cảnh app gửi lên (kết quả câu hỏi trước): chỉ nhận giá trị hợp lệ, danh mục/ví phải của chính người dùng.
  static Map<String, dynamic>? sanitizeContext(
      Object? raw, List<Map<String, dynamic>> cats, List<Map<String, dynamic>> wallets) {
    if (raw is! Map) return null;
    final intent = raw['intent'];
    if (intent is! String || !intents.contains(intent) || intent == 'unknown') return null;
    final period = periods.contains(raw['period']) ? raw['period'] as String : 'this_month';
    final d = raw['days'];
    final days = d is num && d >= 1 && d <= 366 ? d.toInt() : null;
    Map<String, dynamic>? byId(List<Map<String, dynamic>> rows, Object? id) =>
        id is String ? rows.where((r) => r['id'] == id).firstOrNull : null;
    final kw = raw['keyword'];
    final mo = _okMonth(raw['month']), yr = _okYear(raw['year']);
    var per = period == 'last_n_days' && days == null ? 'last_30_days' : period;
    if ((per == 'month' && mo == null) || (per == 'year' && yr == null)) per = 'this_month';
    return {
      'intent': intent,
      'period': per,
      'days': days,
      'month': mo,
      'year': yr,
      'category': byId(cats, raw['category_id']),
      'wallet': byId(wallets, raw['wallet_id']),
      'keyword': kw is String && RegExp(r'^[a-z0-9 ]{2,30}$').hasMatch(kw) ? kw : null,
    };
  }

  /// Ghép câu hỏi nối tiếp với câu trước: phần nào câu mới không nói rõ thì lấy từ câu trước.
  static Map<String, dynamic> mergeContext(Map<String, dynamic> q, Map<String, dynamic>? ctx) {
    final intentExplicit = q['intentExplicit'] != false;
    if (ctx == null || !(q['followUp'] == true || !intentExplicit)) return q;
    // Câu không nhận ra được gì (vd "thời tiết thế nào") thì không ghép, để trả lời là chưa hiểu.
    final recognized = intentExplicit || q['periodExplicit'] == true ||
        q['category'] != null || q['wallet'] != null || q['keyword'] != null;
    if (!recognized) return q;
    final out = Map<String, dynamic>.from(q);
    if (!intentExplicit) out['intent'] = ctx['intent'];
    if (q['periodExplicit'] != true) {
      out['period'] = ctx['period'];
      out['days'] = ctx['days'];
      out['month'] = ctx['month'];
      out['year'] = ctx['year'];
    }
    final hasFilter = q['category'] != null || q['wallet'] != null || q['keyword'] != null;
    if (!hasFilter) {
      out['category'] = ctx['category'];
      out['wallet'] = ctx['wallet'];
      out['keyword'] = ctx['keyword'];
    }
    final cat = out['category'] as Map<String, dynamic>?;
    if (cat != null && cat['type'] == 'income' && out['intent'] == 'spend_total') out['intent'] = 'income_total';
    if (cat != null && cat['type'] == 'expense' && out['intent'] == 'income_total') out['intent'] = 'spend_total';
    return out;
  }

  /// Ngữ cảnh trả về cho app để gửi kèm câu hỏi sau (chỉ mã, không có số liệu).
  static Map<String, dynamic>? contextOf(Map<String, dynamic> q) => q['intent'] == 'unknown'
      ? null
      : {
          'intent': q['intent'],
          'period': q['period'],
          'days': q['days'],
          'month': q['month'],
          'year': q['year'],
          'category_id': (q['category'] as Map?)?['id'],
          'wallet_id': (q['wallet'] as Map?)?['id'],
          'keyword': q['keyword'],
        };

  /// Câu chỉ gồm kỳ thời gian và vài từ đệm (vd "hôm nay", "còn tuần này?").
  static bool _onlyPeriod(String t) {
    var x = t.replaceAll(RegExp(r'\d+'), ' ');
    for (final w in ['hom nay', 'hom qua', 'tuan nay', 'tuan truoc', 'tuan qua', 'thang nay', 'thang truoc', 'thang qua', 'nam nay',
      'nam ngoai', 'nam truoc', 'ngay qua', 'gan day', 'vua qua', 'thang', 'nam', 'ngay', 'tuan', 'con', 'the', 'thi', 'sao', 'nao',
      'vay', 'toi', 't', 'minh', 'nhi', 'a', 'oi', 'roi', 'r', 'nua', 'trong', 'cua', 'ky']) {
      x = x.replaceAll(RegExp('(^|[^a-z])${RegExp.escape(w)}(?=[^a-z]|\$)'), ' ');
    }
    return x.replaceAll(RegExp(r'[^a-z]'), '').isEmpty;
  }

  static bool _has(String folded, String phrase) =>
      RegExp('(^|[^a-z0-9])${RegExp.escape(phrase)}([^a-z0-9]|\$)').hasMatch(folded);

  /// Bộ hiểu câu theo quy tắc (không cần AI).
  static Map<String, dynamic> basicIntent(
      String question, List<Map<String, dynamic>> cats, List<Map<String, dynamic>> wallets) {
    final t = fold(question).replaceAll(RegExp(r'\s+'), ' ').trim();
    bool any(List<String> ws) => ws.any((w) => _has(t, w));

    var period = 'this_month';
    // "so với tháng trước" chỉ mốc so sánh, không phải kỳ được hỏi: bỏ cụm này khi xác định kỳ.
    final tp = t.replaceAll(RegExp(r'(so voi|so sanh voi|hon|voi|bang) (hom|tuan|thang|nam) (truoc|roi|qua|kia)'), ' ');
    const periodWords = <String, List<String>>{
      'last_7_days': ['7 ngay', 'bay ngay', 'mot tuan qua', 'tuan qua', 'tuan vua qua', 'may ngay qua', 'may hom nay', 'gan day'],
      'last_30_days': ['30 ngay', 'ba muoi ngay', 'thang qua', 'mot thang qua'],
      'last_year': ['nam ngoai', 'nam truoc', 'nam roi'],
      'yesterday': ['hom qua'],
      'today': ['hom nay'],
      'last_week': ['tuan truoc', 'tuan roi'],
      'this_week': ['tuan nay'],
      'last_month': ['thang truoc', 'thang roi'],
      'this_year': ['nam nay', 'ca nam'],
      'this_month': ['thang nay'],
    };
    int? days;
    var periodExplicit = false;
    final m = RegExp(r'(\d{1,3}) (ngay|tuan|thang) (qua|truoc|vua qua|gan day|gan nhat|nay|vua roi)').firstMatch(tp);
    if (m != null) {
      final n = int.parse(m.group(1)!) * switch (m.group(2)) { 'tuan' => 7, 'thang' => 30, _ => 1 };
      if (n >= 1 && n <= 366) {
        period = 'last_n_days';
        days = n;
        periodExplicit = true;
      }
    }
    int? month, year;
    if (days == null) {
      final mm = RegExp(r'thang (\d{1,2})(?:(?: nam |/|-| )(\d{4}))?').firstMatch(tp);
      final mon = mm == null ? null : int.parse(mm.group(1)!);
      if (mon != null && mon >= 1 && mon <= 12) {
        period = 'month';
        month = mon;
        year = mm!.group(2) == null ? null : _okYear(int.parse(mm.group(2)!));
        periodExplicit = true;
      } else {
        final yy = RegExp(r'nam (\d{4})').firstMatch(tp);
        final y = yy == null ? null : _okYear(int.parse(yy.group(1)!));
        if (y != null) {
          period = 'year';
          year = y;
          periodExplicit = true;
        }
      }
    }
    if (days == null && !periodExplicit) {
      for (final e in periodWords.entries) {
        if (e.value.any((w) => _has(tp, w))) {
          period = e.key;
          periodExplicit = true;
          break;
        }
      }
    }

    // Danh mục: tên danh mục dài nhất xuất hiện trong câu.
    Map<String, dynamic>? cat;
    for (final c in cats) {
      final n = fold(c['name'] as String);
      if (n.length >= 2 && _has(t, n) && (cat == null || n.length > fold(cat['name'] as String).length)) cat = c;
    }
    Map<String, dynamic>? wal;
    for (final w in wallets) {
      final n = fold(w['name'] as String);
      if (n.length >= 2 && _has(t, n) && (wal == null || n.length > fold(wal['name'] as String).length)) wal = w;
    }
    String? keyword;
    if (cat == null) {
      for (final e in itemKeywords.entries) {
        if (e.value.any((k) => _has(t, k))) {
          keyword = e.value.first;
          break;
        }
      }
    }

    String intent;
    var intentExplicit = true;
    if (any(['ngan sach', 'vuot', 'han muc'])) {
      intent = 'budget_status';
    } else if (any(['tiet kiem', 'du bao nhieu', 'con du', 'du ra', 'loi hay lo', 'lai hay lo', 'chenh lech', 'thu chi', 'thu va chi', 'am hay duong', 'bi am', 'lo khong', 'loi khong'])) {
      intent = 'net';
    } else if (any(['so du', 'con bao nhieu tien', 'trong vi', 'tai san']) || (wal != null && any(['con bao nhieu', 'con lai', 'con']))) {
      intent = 'wallet_balance';
    } else if (any(['ngay nao', 'nhung ngay', 'theo ngay', 'tung ngay', 'cac ngay', 'hom nao', 'bua nao'])) {
      intent = 'by_day';
    } else if (any(['so voi', 'so sanh', 'tang hay giam', 'tang khong', 'giam khong', 'nhieu hon', 'it hon'])) {
      intent = 'compare';
    } else if (any(['trung binh', 'moi ngay', 'binh quan'])) {
      intent = 'daily_average';
    } else if (any(['lon nhat', 'dat nhat', 'to nhat', 'ton nhat', 'nhieu tien nhat'])) {
      intent = 'top_expenses';
    } else if (any(['giao dich', 'cac khoan', 'nhung khoan', 'khoan nao', 'mon nao', 'liet ke', 'danh sach', 'chi tiet',
        'la gi', 'gom nhung', 'gom gi', 'nhung mon', 'cac mon'])) {
      intent = 'list_transactions';
    } else if (any(['nhieu nhat', 'vao dau', 'cho viec gi', 'vao viec gi', 'danh muc nao', 'top', 'nhung gi',
        'tieu gi', 'chi gi', 'mua gi', 'xai gi', 'cai gi', 'chi vao', 'tieu vao', 'tien di dau'])) {
      intent = 'top_categories';
    } else if (any(['thu nhap', 'thu ve', 'luong', 'kiem duoc', 'nhan duoc', 'tong thu']) ||
        cat?['type'] == 'income') {
      intent = 'income_total';
    } else if (any(['chi', 'tieu', 'het bao nhieu', 'ton', 'mat bao nhieu', 'tra bao nhieu', 'bao nhieu tien'])) {
      intent = 'spend_total';
    } else if (cat != null || keyword != null) {
      intent = 'spend_total';
      intentExplicit = false; // chỉ nhắc danh mục/món, chưa nói muốn hỏi gì
    } else {
      intent = 'unknown';
      intentExplicit = false;
    }
    // Câu hỏi nối tiếp: "còn tháng trước thì sao?", "vậy ăn uống thì?", "thế còn ví MoMo?"
    final followUp = RegExp(r'^(con|the con|vay|vay con|the|con voi|con ve|con cho)\b').hasMatch(t) ||
        RegExp(r'(thi sao|the nao|thi the nao|thi|sao|nhi|nua)\??$').hasMatch(t) ||
        // "9 khoản đó là gì", "các giao dịch ấy", "những khoản vừa rồi": nói về kết quả câu trước.
        RegExp(r'(do|ay|kia) la gi|(khoan|giao dich|cai|mon)( nay)? (do|ay|kia|vua roi|o tren|vua xong)\b').hasMatch(t);
    return {
      'intent': intent,
      'period': period,
      'days': days,
      'month': month,
      'year': year,
      'category': cat,
      'wallet': wal,
      'keyword': keyword,
      'intentExplicit': intentExplicit,
      'periodExplicit': periodExplicit,
      'onlyPeriod': periodExplicit && _onlyPeriod(t),
      'followUp': followUp,
    };
  }

  // ---------------------------------------------------------------- kỳ thời gian

  static const _periodLabel = {
    'today': 'Hôm nay',
    'yesterday': 'Hôm qua',
    'this_week': 'Tuần này',
    'last_week': 'Tuần trước',
    'this_month': 'Tháng này',
    'last_month': 'Tháng trước',
    'this_year': 'Năm nay',
    'last_7_days': '7 ngày qua',
    'last_30_days': '30 ngày qua',
  };

  /// Khoảng [s, e) theo giờ địa phương của người dùng; [ln] là thời điểm hiện tại (giờ địa phương).
  static ({DateTime s, DateTime e, DateTime ps, DateTime pe, bool ongoing, String label, String prevLabel})
      range(String period, DateTime ln, {int? days, int? month, int? year}) {
    final today = DateTime.utc(ln.year, ln.month, ln.day);
    const d1 = Duration(days: 1);
    late DateTime s, e, ps;
    late String label, prevLabel;
    switch (period) {
      case 'today':
        s = today; e = today.add(d1); ps = s.subtract(d1); prevLabel = 'hôm qua';
      case 'yesterday':
        s = today.subtract(d1); e = today; ps = s.subtract(d1); prevLabel = 'hôm kia';
      case 'this_week':
        s = today.subtract(Duration(days: today.weekday - 1)); e = s.add(const Duration(days: 7));
        ps = s.subtract(const Duration(days: 7)); prevLabel = 'tuần trước';
      case 'last_week':
        e = today.subtract(Duration(days: today.weekday - 1)); s = e.subtract(const Duration(days: 7));
        ps = s.subtract(const Duration(days: 7)); prevLabel = 'tuần trước đó';
      case 'last_month':
        s = DateTime.utc(ln.year, ln.month - 1, 1); e = DateTime.utc(ln.year, ln.month, 1);
        ps = DateTime.utc(ln.year, ln.month - 2, 1); prevLabel = 'tháng ${ps.month}/${ps.year}';
      case 'this_year':
        s = DateTime.utc(ln.year, 1, 1); e = DateTime.utc(ln.year + 1, 1, 1);
        ps = DateTime.utc(ln.year - 1, 1, 1); prevLabel = 'năm ${ln.year - 1}';
      case 'last_7_days':
        s = today.subtract(const Duration(days: 6)); e = today.add(d1);
        ps = s.subtract(const Duration(days: 7)); prevLabel = '7 ngày trước đó';
      case 'month':
        final mo = (month ?? ln.month).clamp(1, 12);
        // Không nói năm: lấy lần gần nhất không ở tương lai (tháng 10 hỏi vào tháng 2 là tháng 10 năm trước).
        final y = year ?? (mo > ln.month ? ln.year - 1 : ln.year);
        s = DateTime.utc(y, mo, 1); e = DateTime.utc(y, mo + 1, 1);
        ps = DateTime.utc(y, mo - 1, 1); prevLabel = 'tháng ${ps.month}/${ps.year}';
      case 'year':
        final y = year ?? ln.year;
        s = DateTime.utc(y, 1, 1); e = DateTime.utc(y + 1, 1, 1);
        ps = DateTime.utc(y - 1, 1, 1); prevLabel = 'năm ${y - 1}';
      case 'last_year':
        s = DateTime.utc(ln.year - 1, 1, 1); e = DateTime.utc(ln.year, 1, 1);
        ps = DateTime.utc(ln.year - 2, 1, 1); prevLabel = 'năm ${ln.year - 2}';
      case 'last_n_days':
        final n = (days ?? 30).clamp(1, 366);
        s = today.subtract(Duration(days: n - 1)); e = today.add(d1);
        ps = s.subtract(Duration(days: n)); prevLabel = '$n ngày trước đó';
      case 'last_30_days':
        s = today.subtract(const Duration(days: 29)); e = today.add(d1);
        ps = s.subtract(const Duration(days: 30)); prevLabel = '30 ngày trước đó';
      default: // this_month
        s = DateTime.utc(ln.year, ln.month, 1); e = DateTime.utc(ln.year, ln.month + 1, 1);
        ps = DateTime.utc(ln.year, ln.month - 1, 1); prevLabel = 'tháng ${ps.month}/${ps.year}';
    }
    label = switch (period) {
      'this_month' || 'last_month' => '${_periodLabel[period]} (${s.month}/${s.year})',
      'this_year' => 'Năm nay (${s.year})',
      'last_year' => 'Năm ngoái (${s.year})',
      'month' => 'Tháng ${s.month}/${s.year}',
      'year' => 'Năm ${s.year}',
      'last_n_days' => '${(days ?? 30).clamp(1, 366)} ngày qua',
      _ => _periodLabel[period] ?? 'Tháng này',
    };
    // Kỳ chưa hết thì so với cùng số ngày đã trôi qua của kỳ trước (giống màn Báo cáo).
    final ongoing = ln.isBefore(e) && !ln.isBefore(s);
    final pe = ongoing ? ps.add(ln.difference(s)) : s;
    if (ongoing && !['today', 'last_7_days', 'last_30_days', 'last_n_days'].contains(period)) prevLabel = 'cùng kỳ $prevLabel';
    return (s: s, e: e, ps: ps, pe: pe.isAfter(s) ? s : pe, ongoing: ongoing, label: label, prevLabel: prevLabel);
  }

  static String _ts(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';

  // ---------------------------------------------------------------- tính toán và trả lời

  static const _txBase = '''
    FROM transactions t
    JOIN wallets w ON w.id = t.wallet_id
    LEFT JOIN currency_rates cr ON cr.user_id = t.user_id AND cr.currency = w.currency
    WHERE t.user_id = @u AND t.deleted_at IS NULL AND t.source <> 'system' AND t.type = @type
      AND t.occurred_at >= (@s::timestamp AT TIME ZONE @tz) AND t.occurred_at < (@e::timestamp AT TIME ZONE @tz)
      AND (@c::uuid IS NULL OR t.category_id = @c::uuid)
      AND (@w::uuid IS NULL OR t.wallet_id = @w::uuid)
      AND (@k::text IS NULL OR lower(f_unaccent(coalesce(t.note, ''))) LIKE '%' || @k::text || '%')''';

  static const _vnd = 'to_base_vnd(t.amount, w.currency, cr.rate_hundredths)';

  Future<({int total, int n, bool approx})> _sum(Map<String, dynamic> p, DateTime s, DateTime e) async {
    final r = await db.one(
        'SELECT COALESCE(sum($_vnd), 0)::bigint AS total, count(*)::int AS n, '
        "COALESCE(bool_or(w.currency <> 'VND'), FALSE) AS approx $_txBase",
        {...p, 's': _ts(s), 'e': _ts(e)});
    return (total: r!['total'] as int, n: r['n'] as int, approx: r['approx'] == true);
  }

  /// Kỳ được hỏi không có dữ liệu: gợi ý dựa trên khoản gần nhất trước kỳ đó, hoặc ngày bắt đầu ghi chép.
  Future<String> _emptyHint(Map<String, dynamic> p, DateTime periodEnd) async {
    final noPeriod = _txBase.replaceFirst(
        'AND t.occurred_at >= (@s::timestamp AT TIME ZONE @tz) AND t.occurred_at < (@e::timestamp AT TIME ZONE @tz)', '');
    final verb = p['type'] == 'income' ? 'thu' : 'chi';
    final before = await db.one(
        "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM/YYYY') AS d, $_vnd::bigint AS v $noPeriod "
        'AND t.occurred_at < (@e::timestamp AT TIME ZONE @tz) ORDER BY t.occurred_at DESC LIMIT 1',
        {...p, 'e': _ts(periodEnd)});
    if (before != null) {
      return ' Khoản $verb gần nhất trước đó là ngày ${before['d']} (${vnd(before['v'] as int)}), bạn thử hỏi kỳ dài hơn nhé.';
    }
    final first = await db.one(
        "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM/YYYY') AS d $noPeriod ORDER BY t.occurred_at LIMIT 1", p);
    if (first != null) return ' Bạn bắt đầu ghi khoản $verb từ ngày ${first['d']}.';
    return ' Bạn chưa ghi khoản $verb nào.';
  }

  static String _keywordLabel(String k) {
    for (final e in itemKeywords.entries) {
      if (e.value.contains(k)) return e.key;
    }
    return k;
  }

  Future<String> _answer(String userId, Map<String, dynamic> q, List<Map<String, dynamic>> wallets) async {
    final intent = q['intent'] as String;
    if (intent == 'unknown') {
      return 'Mình chưa hiểu câu hỏi này. Mình trả lời được các câu về: tổng chi hoặc thu theo kỳ, '
          'danh mục hay ví; so sánh với kỳ trước; chi nhiều nhất vào đâu; khoản chi lớn nhất; '
          'trung bình mỗi ngày; chi theo từng ngày; liệt kê các giao dịch; thu trừ chi còn dư bao nhiêu; ngân sách còn lại; số dư các ví. Ví dụ: "Tháng này tôi chi bao nhiêu cho Ăn uống?"';
    }
    if (intent == 'wallet_balance') {
      final w = q['wallet'] as Map<String, dynamic>?;
      if (w != null) {
        final cur = (w['currency'] as String?) ?? 'VND';
        final bal = w['balance'] as int;
        return 'Ví ${w['name']} hiện còn ${cur == 'VND' ? vnd(bal) : _foreign(bal, cur)}.';
      }
      return _walletAnswer(userId, wallets);
    }
    if (intent == 'budget_status') return _budgetAnswer(userId);

    final ctx = await db.one(
        'SELECT timezone AS tz, (now() AT TIME ZONE timezone) AS ln FROM user_settings WHERE user_id = @u',
        {'u': userId});
    final tz = ctx!['tz'] as String;
    final ln = ctx['ln'] as DateTime;
    final r = range(q['period'] as String, ln,
        days: q['days'] as int?, month: q['month'] as int?, year: q['year'] as int?);
    final cat = q['category'] as Map<String, dynamic>?;
    final wal = q['wallet'] as Map<String, dynamic>?;
    final kw = q['keyword'] as String?;
    final type = intent == 'income_total' ? 'income' : 'expense';
    final p = {'u': userId, 'tz': tz, 'type': type, 'c': cat?['id'], 'w': wal?['id'], 'k': kw};
    final scope = [
      if (cat != null) '${type == 'income' ? 'thuộc' : 'cho'} danh mục ${cat['name']}',
      if (kw != null) 'cho các khoản có ghi chú chứa "${_keywordLabel(kw)}"',
      if (wal != null) 'từ ví ${wal['name']}',
    ].join(' ');
    final scopeTxt = scope.isEmpty ? '' : ' $scope';
    const approxNote = ' (có quy đổi ngoại tệ theo tỷ giá bạn nhập)';

    switch (intent) {
      case 'spend_total':
      case 'income_total':
        final x = await _sum(p, r.s, r.e);
        final verb = type == 'income' ? 'thu' : 'chi';
        if (x.n == 0) return '${r.label}, bạn chưa có khoản $verb nào$scopeTxt.${await _emptyHint(p, r.e)}';
        return '${r.label}, bạn đã $verb ${vnd(x.total)}$scopeTxt (${x.n} khoản)${x.approx ? approxNote : ''}.';

      case 'compare':
        final cur = await _sum(p, r.s, r.e);
        final prev = await _sum(p, r.ps, r.pe);
        final head = '${r.label}, bạn chi ${vnd(cur.total)}$scopeTxt; ${r.prevLabel} là ${vnd(prev.total)}.';
        if (prev.total == 0) return '$head Kỳ trước chưa có khoản chi nào nên chưa so sánh được phần trăm.';
        final diff = cur.total - prev.total;
        if (diff == 0) return '$head Mức chi không đổi.';
        return '$head ${diff > 0 ? 'Tăng' : 'Giảm'} ${vnd(diff.abs())} (${pct(diff.abs() * 100 / prev.total)}).';

      case 'top_categories':
        final rows = await db.q(
            'SELECT coalesce(c.name, \'Khác\') AS name, sum($_vnd)::bigint AS total '
            '${_txBase.replaceFirst('FROM transactions t', 'FROM transactions t LEFT JOIN categories c ON c.id = t.category_id')} '
            'GROUP BY 1 ORDER BY 2 DESC',
            {...p, 'c': null, 's': _ts(r.s), 'e': _ts(r.e)});
        if (rows.isEmpty) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.${await _emptyHint(p, r.e)}';
        final sum = rows.fold<int>(0, (a, x) => a + (x['total'] as int));
        final lines = [
          for (var i = 0; i < min(5, rows.length); i++)
            '${i + 1}. ${rows[i]['name']}: ${vnd(rows[i]['total'] as int)} '
                '(${((rows[i]['total'] as int) * 100 / sum).round()}%)'
        ];
        final big = await db.one(
            "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM') AS d, coalesce(c.name, '') AS cat, coalesce(t.note, '') AS note, $_vnd::bigint AS v "
            '${_txBase.replaceFirst('FROM transactions t', 'FROM transactions t LEFT JOIN categories c ON c.id = t.category_id')} '
            'ORDER BY v DESC, t.occurred_at DESC LIMIT 1',
            {...p, 's': _ts(r.s), 'e': _ts(r.e)});
        final bigTxt = big == null
            ? ''
            : '\nKhoản lớn nhất: ${big['d']} · ${big['cat']} · ${vnd(big['v'] as int)}'
                '${(big['note'] as String).isEmpty ? '' : ' · ${big['note']}'}';
        return '${r.label}, bạn chi tổng ${vnd(sum)}$scopeTxt, nhiều nhất cho:\n${lines.join('\n')}$bigTxt';

      case 'top_expenses':
        final rows = await db.q(
            "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM') AS d, coalesce(c.name, '') AS cat, "
            'coalesce(t.note, \'\') AS note, $_vnd::bigint AS v '
            '${_txBase.replaceFirst('FROM transactions t', 'FROM transactions t LEFT JOIN categories c ON c.id = t.category_id')} '
            'ORDER BY v DESC, t.occurred_at DESC LIMIT 5',
            {...p, 's': _ts(r.s), 'e': _ts(r.e)});
        if (rows.isEmpty) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.${await _emptyHint(p, r.e)}';
        String short(String s) => s.length > 40 ? '${s.substring(0, 40)}…' : s;
        final lines = [
          for (var i = 0; i < rows.length; i++)
            '${i + 1}. ${rows[i]['d']} · ${rows[i]['cat']} · ${vnd(rows[i]['v'] as int)}'
                '${(rows[i]['note'] as String).isEmpty ? '' : ' · ${short(rows[i]['note'] as String)}'}'
        ];
        return '${r.label}, các khoản chi lớn nhất$scopeTxt:\n${lines.join('\n')}';

      case 'net':
        final inc = await _sum({...p, 'type': 'income', 'c': null, 'k': null}, r.s, r.e);
        final exp = await _sum({...p, 'type': 'expense', 'c': null, 'k': null}, r.s, r.e);
        final walTxt = wal == null ? '' : ' (ví ${wal['name']})';
        if (inc.n == 0 && exp.n == 0) return '${r.label}$walTxt, bạn chưa có khoản thu chi nào.';
        final net = inc.total - exp.total;
        final head = '${r.label}$walTxt, bạn thu ${vnd(inc.total)}, chi ${vnd(exp.total)}';
        final approx = inc.approx || exp.approx ? approxNote : '';
        if (net > 0) {
          final rate = inc.total == 0 ? '' : ', tức để dành được ${pct(net * 100 / inc.total)} thu nhập';
          return '$head: còn dư ${vnd(net)}$rate$approx.';
        }
        if (net == 0) return '$head: vừa đủ, không dư không thiếu$approx.';
        return '$head: chi nhiều hơn thu ${vnd(-net)}$approx. Bạn thử hỏi "Tôi tiêu nhiều nhất vào đâu?" để xem nên bớt khoản nào.';

      case 'list_transactions':
        final rows = await db.q(
            "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM') AS d, coalesce(c.name, '') AS cat, "
            "coalesce(t.note, '') AS note, $_vnd::bigint AS v, w.name AS wal "
            '${_txBase.replaceFirst('FROM transactions t', 'FROM transactions t LEFT JOIN categories c ON c.id = t.category_id')} '
            'ORDER BY t.occurred_at, t.created_at',
            {...p, 's': _ts(r.s), 'e': _ts(r.e)});
        final verb = type == 'income' ? 'thu' : 'chi';
        if (rows.isEmpty) return '${r.label}, bạn chưa có khoản $verb nào$scopeTxt.${await _emptyHint(p, r.e)}';
        final total = rows.fold<int>(0, (a, x) => a + (x['v'] as int));
        String short(String s) => s.length > 40 ? '${s.substring(0, 40)}…' : s;
        const maxShow = 20;
        // Nhiều quá thì hiện các khoản gần nhất (vẫn theo thứ tự thời gian).
        final shown = rows.length > maxShow ? rows.sublist(rows.length - maxShow) : rows;
        final lines = [
          for (final x in shown)
            '• ${x['d']} · ${x['cat']} · ${vnd(x['v'] as int)}${(x['note'] as String).isEmpty ? '' : ' · ${short(x['note'] as String)}'}'
                '${wal == null && wallets.length > 1 ? ' (${x['wal']})' : ''}'
        ];
        final more = rows.length > maxShow
            ? '\n(Hiện $maxShow khoản gần nhất; còn ${rows.length - maxShow} khoản cũ hơn, xem đầy đủ ở tab Giao dịch.)'
            : '';
        return '${r.label}, bạn có ${rows.length} khoản $verb$scopeTxt, tổng ${vnd(total)}:\n${lines.join('\n')}$more';

      case 'by_day':
        final rows = await db.q(
            "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM') AS d, "
            "(t.occurred_at AT TIME ZONE @tz)::date AS day, sum($_vnd)::bigint AS v, count(*)::int AS n "
            '$_txBase GROUP BY 1, 2 ORDER BY 2',
            {...p, 's': _ts(r.s), 'e': _ts(r.e)});
        if (rows.isEmpty) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.${await _emptyHint(p, r.e)}';
        final today = DateTime.utc(ln.year, ln.month, ln.day);
        final span = r.ongoing ? today.difference(r.s).inDays + 1 : r.e.difference(r.s).inDays;
        String line(Map<String, dynamic> x) => '${x['d']}: ${vnd(x['v'] as int)} (${x['n']} khoản)';
        final head = '${r.label}, bạn có chi tiêu vào ${rows.length}/$span ngày$scopeTxt';
        final top = [...rows]..sort((a, b) => (b['v'] as int).compareTo(a['v'] as int));
        final rest = span - rows.length;
        final restTxt = rest > 0 ? '\nCó $rest ngày không chi gì.' : '\nNgày nào cũng có chi tiêu.';
        if (rows.length <= 10) {
          final most = rows.length > 1 ? '\nNhiều nhất là ngày ${top.first['d']} (${vnd(top.first['v'] as int)}).' : '';
          return '$head:\n${rows.map(line).join('\n')}$most';
        }
        return '$head. Những ngày chi nhiều nhất:\n${top.take(5).map(line).join('\n')}$restTxt';

      case 'daily_average':
        final x = await _sum(p, r.s, r.e);
        final today = DateTime.utc(ln.year, ln.month, ln.day);
        final days = r.ongoing ? today.difference(r.s).inDays + 1 : r.e.difference(r.s).inDays;
        if (x.n == 0) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.${await _emptyHint(p, r.e)}';
        return '${r.label}, ${r.ongoing ? 'tính đến hôm nay ' : ''}$days ngày, trung bình mỗi ngày bạn chi ${vnd(x.total ~/ max(1, days))}$scopeTxt '
            '(tổng ${vnd(x.total)})${x.approx ? approxNote : ''}.';
    }
    return 'Mình chưa hiểu câu hỏi này.';
  }

  Future<String> _walletAnswer(String userId, List<Map<String, dynamic>> wallets) async {
    if (wallets.isEmpty) return 'Bạn chưa có ví nào.';
    final rates = {
      for (final r in await db.q('SELECT currency, rate_hundredths FROM currency_rates WHERE user_id = @u', {'u': userId}))
        r['currency'] as String: r['rate_hundredths'] as int
    };
    var total = 0;
    var approx = false;
    final lines = <String>[];
    for (final w in wallets) {
      final cur = (w['currency'] as String?) ?? 'VND';
      final bal = w['balance'] as int;
      lines.add('• ${w['name']}: ${cur == 'VND' ? vnd(bal) : _foreign(bal, cur)}');
      if (w['include_in_total'] == true) {
        if (cur != 'VND') approx = true;
        total += convertMinorToVnd(bal, cur, rates[cur]);
      }
    }
    return 'Số dư các ví:\n${lines.join('\n')}\nTổng tài sản (các ví tính vào tổng): ${vnd(total)}'
        '${approx ? ' (có quy đổi ngoại tệ theo tỷ giá bạn nhập)' : ''}.';
  }

  /// 12.5 -> "12,5%", 58.0 -> "58%".
  static String pct(num v) {
    final r = (v * 10).round() / 10;
    final txt = r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1).replaceAll('.', ',');
    return '$txt%';
  }

  static String _foreign(int minor, String cur) {
    final dec = currencyDecimals(cur);
    final v = minor / pow(10, dec);
    return '${v.toStringAsFixed(dec)} $cur';
  }

  Future<String> _budgetAnswer(String userId) async {
    final items = await db.tx((s) => budgetsWithUsage(s, userId));
    if (items.isEmpty) return 'Bạn chưa đặt ngân sách nào. Vào tab Ngân sách để tạo.';
    final lines = [
      for (final b in items)
        '• ${b['name']} (${b['period'] == 'week' ? 'tuần' : 'tháng'}): đã dùng ${vnd(b['spent'] as int)} / '
            '${vnd(b['amount_limit'] as int)} (${pct((b['percent'] as num).toDouble())}) — '
            '${(b['remaining'] as int) >= 0 ? 'còn ${vnd(b['remaining'] as int)}, khoảng ${vnd(b['daily_allowance'] as int)}/ngày trong ${b['days_left']} ngày tới' : 'đã vượt ${vnd(-(b['remaining'] as int))}'}'
    ];
    return 'Tình hình ngân sách:\n${lines.join('\n')}';
  }
}
