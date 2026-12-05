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
    'daily_average', 'budget_status', 'wallet_balance', 'unknown',
  ];
  static const periods = [
    'today', 'yesterday', 'this_week', 'last_week', 'this_month', 'last_month',
    'this_year', 'last_7_days', 'last_30_days',
  ];

  /// Câu hỏi mẫu hiện trên màn hình chat.
  static const suggestions = [
    'Tháng này tôi chi bao nhiêu?',
    'So với tháng trước thế nào?',
    'Tôi tiêu nhiều nhất vào đâu?',
    'Khoản chi lớn nhất tuần này?',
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
- budget_status: ngân sách còn bao nhiêu, có vượt không
- wallet_balance: số dư ví, còn bao nhiêu tiền trong ví
- unknown: không thuộc các loại trên
period: today, yesterday, this_week, last_week, this_month, last_month, this_year, last_7_days, last_30_days (mặc định this_month).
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
    },
    'required': ['intent', 'period'],
  };

  Future<Map<String, dynamic>> ask(String userId, String question) async {
    final remaining = await ai.consume(userId, 'chat', config.aiChatPerDay);
    final cats = await db.q(
        'SELECT id::text AS id, name, type FROM categories WHERE user_id = @u AND NOT is_hidden ORDER BY name',
        {'u': userId});
    final wallets = await db.q(
        'SELECT id::text AS id, name, currency, balance, include_in_total FROM wallets '
        'WHERE user_id = @u AND NOT is_archived ORDER BY created_at',
        {'u': userId});

    Map<String, dynamic>? q;
    var engine = 'basic';
    if (await ai.canUseThirdPartyAi(userId)) {
      final out = await ai.gemini.generateJson(
        systemInstruction: _instruction,
        input: {
          'question': question,
          'categories': cats.map((c) => c['name']).toList(),
          'wallets': wallets.map((w) => w['name']).toList(),
        },
        schema: _schema,
      );
      if (out != null) {
        q = sanitize(out, cats, wallets);
        engine = 'gemini';
      }
    }
    q ??= basicIntent(question, cats, wallets);
    final answer = await _answer(userId, q, wallets);
    return {
      'engine': engine,
      'intent': q['intent'],
      'period': q['period'],
      'answer': answer,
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
    return {'intent': intent, 'period': period, 'category': cat, 'wallet': wal, 'keyword': keyword};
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
    final tp = t.replaceAll(RegExp(r'so (voi|sanh voi) (hom|tuan|thang|nam) (truoc|roi|qua|kia)'), ' ');
    const periodWords = <String, List<String>>{
      'last_7_days': ['7 ngay', 'bay ngay', 'mot tuan qua'],
      'last_30_days': ['30 ngay', 'ba muoi ngay'],
      'yesterday': ['hom qua'],
      'today': ['hom nay'],
      'last_week': ['tuan truoc', 'tuan roi'],
      'this_week': ['tuan nay'],
      'last_month': ['thang truoc', 'thang roi'],
      'this_year': ['nam nay', 'ca nam'],
      'this_month': ['thang nay'],
    };
    for (final e in periodWords.entries) {
      if (e.value.any((w) => _has(tp, w))) {
        period = e.key;
        break;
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

    final String intent;
    if (any(['ngan sach', 'vuot', 'han muc'])) {
      intent = 'budget_status';
    } else if (any(['so du', 'con bao nhieu tien', 'trong vi', 'tai san'])) {
      intent = 'wallet_balance';
    } else if (any(['so voi', 'so sanh', 'tang hay giam', 'tang khong', 'giam khong', 'nhieu hon', 'it hon'])) {
      intent = 'compare';
    } else if (any(['trung binh', 'moi ngay', 'binh quan'])) {
      intent = 'daily_average';
    } else if (any(['lon nhat', 'dat nhat', 'to nhat', 'khoan nao', 'mon nao'])) {
      intent = 'top_expenses';
    } else if (any(['nhieu nhat', 'vao dau', 'cho viec gi', 'danh muc nao', 'top'])) {
      intent = 'top_categories';
    } else if (any(['thu nhap', 'thu ve', 'luong', 'kiem duoc', 'nhan duoc', 'tong thu']) ||
        cat?['type'] == 'income') {
      intent = 'income_total';
    } else if (any(['chi', 'tieu', 'het bao nhieu', 'ton', 'mat bao nhieu', 'tra bao nhieu', 'bao nhieu tien']) ||
        cat != null ||
        keyword != null) {
      intent = 'spend_total';
    } else {
      intent = 'unknown';
    }
    return {'intent': intent, 'period': period, 'category': cat, 'wallet': wal, 'keyword': keyword};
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
      range(String period, DateTime ln) {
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
      _ => _periodLabel[period] ?? 'Tháng này',
    };
    // Kỳ chưa hết thì so với cùng số ngày đã trôi qua của kỳ trước (giống màn Báo cáo).
    final ongoing = ln.isBefore(e) && !ln.isBefore(s);
    final pe = ongoing ? ps.add(ln.difference(s)) : s;
    if (ongoing && !['today', 'last_7_days', 'last_30_days'].contains(period)) prevLabel = 'cùng kỳ $prevLabel';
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
          'trung bình mỗi ngày; ngân sách còn lại; số dư các ví. Ví dụ: "Tháng này tôi chi bao nhiêu cho Ăn uống?"';
    }
    if (intent == 'wallet_balance') return _walletAnswer(userId, wallets);
    if (intent == 'budget_status') return _budgetAnswer(userId);

    final ctx = await db.one(
        'SELECT timezone AS tz, (now() AT TIME ZONE timezone) AS ln FROM user_settings WHERE user_id = @u',
        {'u': userId});
    final tz = ctx!['tz'] as String;
    final ln = ctx['ln'] as DateTime;
    final r = range(q['period'] as String, ln);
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
        if (x.n == 0) return '${r.label}, bạn chưa có khoản $verb nào$scopeTxt.';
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
        if (rows.isEmpty) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.';
        final sum = rows.fold<int>(0, (a, x) => a + (x['total'] as int));
        final lines = [
          for (var i = 0; i < min(5, rows.length); i++)
            '${i + 1}. ${rows[i]['name']}: ${vnd(rows[i]['total'] as int)} '
                '(${((rows[i]['total'] as int) * 100 / sum).round()}%)'
        ];
        return '${r.label}, bạn chi tổng ${vnd(sum)}$scopeTxt, nhiều nhất cho:\n${lines.join('\n')}';

      case 'top_expenses':
        final rows = await db.q(
            "SELECT to_char(t.occurred_at AT TIME ZONE @tz, 'DD/MM') AS d, coalesce(c.name, '') AS cat, "
            'coalesce(t.note, \'\') AS note, $_vnd::bigint AS v '
            '${_txBase.replaceFirst('FROM transactions t', 'FROM transactions t LEFT JOIN categories c ON c.id = t.category_id')} '
            'ORDER BY v DESC, t.occurred_at DESC LIMIT 5',
            {...p, 's': _ts(r.s), 'e': _ts(r.e)});
        if (rows.isEmpty) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.';
        String short(String s) => s.length > 40 ? '${s.substring(0, 40)}…' : s;
        final lines = [
          for (var i = 0; i < rows.length; i++)
            '${i + 1}. ${rows[i]['d']} · ${rows[i]['cat']} · ${vnd(rows[i]['v'] as int)}'
                '${(rows[i]['note'] as String).isEmpty ? '' : ' · ${short(rows[i]['note'] as String)}'}'
        ];
        return '${r.label}, các khoản chi lớn nhất$scopeTxt:\n${lines.join('\n')}';

      case 'daily_average':
        final x = await _sum(p, r.s, r.e);
        final today = DateTime.utc(ln.year, ln.month, ln.day);
        final days = r.ongoing ? today.difference(r.s).inDays + 1 : r.e.difference(r.s).inDays;
        if (x.n == 0) return '${r.label}, bạn chưa có khoản chi nào$scopeTxt.';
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
