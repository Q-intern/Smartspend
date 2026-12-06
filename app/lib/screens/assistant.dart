import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/currencies.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/voice_input.dart';
import '../models/models.dart';
import '../state/app_data.dart';
import '../state/overview_calculator.dart';
import '../widgets/common.dart';
import 'ai_chat_screen.dart' show ChatMessage;
import 'ai_input_screen.dart';
import 'ai_screen.dart';
import 'budget_screens.dart';
import 'camera_screen.dart';
import 'legal_screens.dart';

/// Màn chính kiểu "trợ lý": phía trên là các thẻ số liệu (truyền vào qua [header]), phía dưới là trợ lý.
/// Trợ lý tóm tắt hôm nay, đưa các thẻ gợi ý AI có nút làm ngay, và nhận một ô nhập chung:
/// - câu ghi chi tiêu ("trưa nay ăn phở 45k") -> bản nháp ngay trong khung, nút Lưu / Sửa (UC11);
/// - câu hỏi ("tháng này tôi chi bao nhiêu?") -> câu trả lời do server tính (UC20);
/// - micro (giọng nói) và camera (AI đọc ảnh, UC21).
/// Cuộc trò chuyện chỉ nằm trên màn hình, không lưu lại (giống màn Hỏi AI).
class AssistantPanel extends StatefulWidget {
  final List<Widget> header;
  final Future<void> Function() onRefresh;
  /// Khoảng chừa ở đáy cho thanh điều hướng nổi (không tính lúc bàn phím đang mở).
  final double navInset;
  final DateTime? nowOverride;
  const AssistantPanel({super.key, required this.header, required this.onRefresh, this.navInset = 0, this.nowOverride});
  @override
  State<AssistantPanel> createState() => AssistantPanelState();
}

/// Một tin trong khung trợ lý.
sealed class AsstMsg {}

class AsstText extends AsstMsg {
  final ChatMessage m;
  AsstText(this.m);
}

class AsstDraft extends AsstMsg {
  List<TxDraft> drafts;
  final String? engine;
  bool saved = false;
  AsstDraft(this.drafts, this.engine);
  bool get complete => drafts.every((d) => (d.amount ?? 0) > 0 && d.categoryId != null && d.walletId != null);
}

/// Câu có dạng câu hỏi thì gửi cho "Hỏi AI"; còn lại coi là câu ghi chi tiêu.
bool looksLikeQuestion(String s) {
  final f = s.toLowerCase();
  if (f.contains('?')) return true;
  return RegExp(r'(bao nhiêu|bao nhieu|nhiều nhất|nhieu nhat|thế nào|the nao|ra sao|so với|so voi|còn lại|con lai|'
          r'liệt kê|liet ke|tổng (chi|thu)|tong (chi|thu)|chi gì|tiêu gì|vào đâu|vao dau|mấy khoản|may khoan|'
          r'dư bao|du bao|số dư|so du|ngân sách còn|ngan sach con|tôi (đã )?(chi|tiêu)|toi (da )?(chi|tieu))')
      .hasMatch(f);
}

class AssistantPanelState extends State<AssistantPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <AsstMsg>[];
  List<Insight>? _insights;
  Map<String, dynamic>? _context;
  bool _sending = false;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => loadInsights());
  }

  @override
  void dispose() {
    if (_listening) VoiceInput.instance.stop();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> loadInsights() async {
    try {
      final r = await context.read<ApiClient>().get('/ai/insights');
      if (!mounted) return;
      setState(() => _insights = ((r['items'] as List?) ?? [])
          .map((e) => Insight.fromJson(Map<String, dynamic>.from(e)))
          .where((i) => i.status != 'dismissed')
          .take(2)
          .toList());
    } catch (_) {
      if (mounted) setState(() => _insights = const []);
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  void _say(String text, {bool fromUser = false, String? engine}) {
    setState(() => _messages.add(AsstText(ChatMessage(fromUser, text, engine))));
    _toBottom();
  }

  Future<void> send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _sending) return;
    if (text.length > 300) return showInfo(context, 'Tối đa 300 ký tự.');
    final api = context.read<ApiClient>();
    _input.clear();
    _say(text, fromUser: true);
    setState(() => _sending = true);
    try {
      if (!looksLikeQuestion(text)) {
        if (!await ensureThirdPartyAiConsent(context) || !mounted) {
          if (mounted) _say('Ghi chi tiêu bằng câu cần bật AI bên thứ ba. Bạn vẫn có thể bấm + để nhập tay, hoặc hỏi mình về chi tiêu.');
          return;
        }
        final r = await api.post('/ai/parse', {'text': text});
        final drafts = ((r['items'] as List?) ?? []).map((e) => TxDraft.fromJson(Map<String, dynamic>.from(e))).toList();
        if (!mounted) return;
        if (drafts.any((d) => d.amount != null)) {
          // Câu không nói ví nào: chọn sẵn ví VND đầu tiên như form nhập tay (bấm Sửa để đổi ví khác).
          final wallet = context.read<AppData>().defaultWallet;
          for (final d in drafts) {
            d.walletId ??= wallet?.id;
          }
          setState(() => _messages.add(AsstDraft(drafts, r['engine'] as String?)));
          _toBottom();
          return;
        }
      }
      final r = await api.post('/ai/chat', {'question': text, if (_context != null) 'context': _context});
      if (!mounted) return;
      final c = r['context'];
      _context = c is Map ? Map<String, dynamic>.from(c) : null;
      _say('${r['answer']}', engine: r['engine'] as String?);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    } catch (_) {
      if (mounted) _say('Không gửi được, kiểm tra kết nối rồi thử lại nhé.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _saveDraft(AsstDraft m) async {
    final data = context.read<AppData>();
    if (!m.complete) return _editDraft(m);
    try {
      for (final d in m.drafts) {
        await data.createTx(d, source: 'ai');
      }
      if (mounted) setState(() => m.saved = true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Mở màn xem trước để sửa. Lưu ở đó thì thẻ thành "Đã lưu" (chỉ còn các khoản đã lưu, khoản bị bỏ ở màn sửa
  /// không tính); thoát ra không lưu thì thẻ giữ nguyên nút (các chỗ đã sửa như ví, danh mục vẫn giữ trong bản nháp).
  Future<void> _editDraft(AsstDraft m) async {
    final saved = await Navigator.push<List<TxDraft>>(
        context, MaterialPageRoute(builder: (_) => AiPreviewScreen(drafts: m.drafts, engine: m.engine)));
    if (!mounted || saved == null || saved.isEmpty) return;
    setState(() {
      m.drafts = saved;
      m.saved = true;
    });
  }

  Future<void> _toggleVoice() async {
    final voice = VoiceInput.instance;
    if (_listening) return voice.stop();
    FocusScope.of(context).unfocus();
    bool ok;
    try {
      ok = await voice.init();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) return showInfo(context, 'Không dùng được nhận giọng nói: máy chưa cấp quyền micro hoặc không có dịch vụ giọng nói.');
    setState(() => _listening = true);
    var sent = false;
    await voice.start(
      onText: (t, isFinal) {
        if (!mounted) return;
        setState(() => _input.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length)));
        if (isFinal && t.trim().isNotEmpty && !sent) {
          sent = true;
          send(t);
        }
      },
      onDone: (error) {
        if (!mounted) return;
        setState(() => _listening = false);
        if (error != null && !sent) showInfo(context, voiceErrorMessage(error));
      },
    );
  }

  /// Mở "Chụp trước, nhập sau": chụp xong chọn để AI đọc ảnh, tự gõ một câu, hoặc chỉ đính kèm ảnh rồi nhập tay.
  /// Không hỏi đồng ý AI ở đây: chỉ hỏi khi người dùng chọn cách có dùng AI.
  void _camera() =>
      Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CameraScreen(quickInput: true)));

  Future<void> _act(Insight i) async {
    final a = i.action!;
    final data = context.read<AppData>();
    final cat = data.categories
        .where((c) => c.type == 'expense' && c.name.toLowerCase() == '${a['category']}'.toLowerCase())
        .firstOrNull;
    if (cat == null) return showInfo(context, 'Không còn danh mục "${a['category']}". Hãy tạo ngân sách thủ công.');
    final api = context.read<ApiClient>();
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BudgetFormScreen(
            presetName: 'Ngân sách ${a['category']}', presetAmount: (a['amount'] as num?)?.toInt(), presetCategoryId: cat.id),
      ),
    );
    if (ok == true) {
      await api.patch('/ai/insights/${i.id}', {'status': 'acted'}).catchError((_) => null);
      loadInsights();
    }
  }

  Future<void> _dismiss(Insight i) async {
    setState(() => _insights?.remove(i));
    await context.read<ApiClient>().patch('/ai/insights/${i.id}', {'status': 'dismissed'}).catchError((_) => null);
  }

  /// Tin chào đầu: hôm nay đã chi bao nhiêu, ngân sách chính còn bao nhiêu mỗi ngày.
  String _summary(AppData d) {
    final now = widget.nowOverride ?? DateTime.now();
    final today = OverviewCalculator.compute(
      walletFilter: WalletTypeFilter.all,
      period: OverviewPeriod.day,
      now: now,
      wallets: d.wallets,
      transactions: d.overviewMonthTxs,
      currencyRates: d.currencyRates,
    );
    final spent = today.expense > 0 ? 'Hôm nay bạn đã chi ${vnd(today.expense)}' : 'Hôm nay bạn chưa ghi khoản chi nào';
    final raw = d.overview?['main_budget'];
    if (raw is! Map) return '$spent. Đặt một ngân sách để mình nhắc bạn mỗi ngày nên tiêu bao nhiêu.';
    final b = Budget.fromJson(Map<String, dynamic>.from(raw));
    if (b.remaining <= 0) return '$spent. Ngân sách "${b.name}" đã dùng hết, cân nhắc trước khi chi thêm nhé.';
    return '$spent. Ngân sách "${b.name}" còn ${vnd(b.remaining)} cho ${b.daysLeft} ngày, khoảng ${vnd(b.dailyAllowance)} mỗi ngày.';
  }

  @override
  Widget build(BuildContext context) {
    final d = context.watch<AppData>();
    final hide = d.hideAmounts;
    String show(String s) => hide ? maskMoneyText(s) : s;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final insights = _insights ?? const <Insight>[];
    return Column(children: [
      Expanded(
        child: RefreshIndicator(
          onRefresh: () async {
            await widget.onRefresh();
            await loadInsights();
          },
          child: ListView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            children: [
              ...widget.header,
              const SizedBox(height: 16),
              Row(children: [
                CircleAvatar(
                  radius: 13,
                  backgroundColor: context.cs.onSurface,
                  child: Icon(Icons.auto_awesome_rounded, size: 15, color: context.cs.surface),
                ),
                const SizedBox(width: 8),
                Text('Trợ lý', style: TextStyle(color: context.muted, fontWeight: FontWeight.w600)),
                const Spacer(),
                TextButton(
                  key: const ValueKey('asst_all_insights'),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiScreen())),
                  child: const Text('Gợi ý & dự báo'),
                ),
              ]),
              const SizedBox(height: 6),
              _Bubble(key: const ValueKey('asst_summary'), text: show(_summary(d))),
              for (final i in insights) _InsightBubble(i: i, show: show, onAct: _act, onDismiss: _dismiss),
              for (final m in _messages)
                switch (m) {
                  AsstText(m: final c) => c.fromUser
                      ? _Bubble(text: c.text, fromUser: true)
                      : _Bubble(text: show(c.text), engine: c.engine),
                  AsstDraft() => _DraftCard(m: m, hide: hide, onSave: () => _saveDraft(m), onEdit: () => _editDraft(m)),
                },
              if (_sending)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Align(alignment: Alignment.centerLeft, child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                ),
              if (_messages.isEmpty) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final s in const ['Tháng này tôi chi bao nhiêu?', 'Tôi tiêu nhiều nhất vào đâu?', 'trưa nay ăn phở 45k'])
                    ActionChip(label: Text(s), onPressed: () => send(s)),
                ]),
              ],
            ],
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(12, 6, 12, keyboard ? 8 : widget.navInset + 8),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          decoration: BoxDecoration(
            color: context.cs.surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: _listening ? context.expenseColor : Theme.of(context).dividerTheme.color ?? context.cs.outlineVariant),
          ),
          child: Row(children: [
            Expanded(
              child: TextField(
                key: const ValueKey('asst_input'),
                controller: _input,
                maxLength: 300,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.send,
                onSubmitted: send,
                decoration: InputDecoration(
                  hintText: _listening ? 'Đang nghe...' : 'Ghi chi tiêu hoặc hỏi gì đó…',
                  counterText: '',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            IconButton(
                key: const ValueKey('asst_camera'),
                tooltip: 'Chụp ảnh (AI đọc hóa đơn hoặc đính kèm)',
                onPressed: _camera,
                icon: const Icon(Icons.photo_camera_outlined)),
            ListenableBuilder(
              listenable: _input,
              builder: (context, _) {
                final typing = _input.text.trim().isNotEmpty && !_listening;
                return IconButton.filled(
                  key: const ValueKey('asst_send'),
                  tooltip: typing ? 'Gửi' : (_listening ? 'Dừng nghe' : 'Nói để nhập'),
                  style: IconButton.styleFrom(backgroundColor: _listening ? context.expenseColor : null),
                  onPressed: _sending ? null : (typing ? () => send(_input.text) : _toggleVoice),
                  icon: Icon(typing ? Icons.arrow_upward_rounded : (_listening ? Icons.stop_rounded : Icons.mic_rounded)),
                );
              },
            ),
          ]),
        ),
      ),
    ]);
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final bool fromUser;
  final String? engine;
  const _Bubble({super.key, required this.text, this.fromUser = false, this.engine});
  @override
  Widget build(BuildContext context) {
    final bg = fromUser ? context.cs.onSurface : context.cs.surface;
    final fg = fromUser ? context.cs.surface : context.cs.onSurface;
    return Align(
      alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(fromUser ? 18 : 4),
            topRight: Radius.circular(fromUser ? 4 : 18),
            bottomLeft: const Radius.circular(18),
            bottomRight: const Radius.circular(18),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, style: TextStyle(color: fg, height: 1.4)),
          if (engine != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(engine == 'gemini' ? '✦ Hiểu câu bằng Gemini' : 'Hiểu câu bằng bộ quy tắc',
                  style: TextStyle(color: context.muted, fontSize: 11)),
            ),
        ]),
      ),
    );
  }
}

class _InsightBubble extends StatelessWidget {
  final Insight i;
  final String Function(String) show;
  final void Function(Insight) onAct, onDismiss;
  const _InsightBubble({required this.i, required this.show, required this.onAct, required this.onDismiss});
  @override
  Widget build(BuildContext context) {
    final a = i.action;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        padding: const EdgeInsets.fromLTRB(13, 10, 6, 10),
        decoration: BoxDecoration(
          color: context.cs.surface,
          borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(4), topRight: Radius.circular(18), bottomLeft: Radius.circular(18), bottomRight: Radius.circular(18)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(show(i.title), style: const TextStyle(fontWeight: FontWeight.w600))),
            InkWell(
              onTap: () => onDismiss(i),
              child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.close, size: 16, color: context.muted)),
            ),
          ]),
          const SizedBox(height: 4),
          Padding(padding: const EdgeInsets.only(right: 8), child: Text(show(i.content), style: const TextStyle(height: 1.4))),
          if (a != null && a['type'] == 'set_budget' && i.status != 'acted')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 36), visualDensity: VisualDensity.compact),
                onPressed: () => onAct(i),
                child: Text('Đặt ngân sách ${a['category']}'),
              ),
            ),
        ]),
      ),
    );
  }
}

class _DraftCard extends StatelessWidget {
  final AsstDraft m;
  final bool hide;
  final VoidCallback onSave, onEdit;
  const _DraftCard({required this.m, required this.hide, required this.onSave, required this.onEdit});
  @override
  Widget build(BuildContext context) {
    final data = context.read<AppData>();
    return Container(
      key: const ValueKey('asst_draft'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.cs.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.cs.primary, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final d in m.drafts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(
                child: Text(
                  [d.note ?? 'Giao dịch', data.categoryById(d.categoryId)?.name ?? 'chưa có danh mục', data.walletById(d.walletId)?.name]
                      .whereType<String>()
                      .join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                d.amount == null
                    ? '?'
                    : (hide
                        ? hiddenMoney
                        : '${d.type == 'income' ? '+' : '-'}'
                            '${formatCurrency(d.amount!, currency: data.walletById(d.walletId)?.currency ?? baseCurrency)}'),
                style: TextStyle(fontWeight: FontWeight.w700, color: d.type == 'income' ? context.incomeColor : context.expenseColor),
              ),
            ]),
          ),
        const SizedBox(height: 6),
        if (m.saved)
          Row(children: [
            Icon(Icons.check_circle, size: 18, color: context.incomeColor),
            const SizedBox(width: 6),
            Text('Đã lưu ${m.drafts.length > 1 ? '${m.drafts.length} giao dịch' : ''}'),
          ])
        else ...[
          if (!m.complete)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('Còn thiếu ${_missing(m.drafts)}, bấm "Bổ sung" để chọn.',
                  style: TextStyle(color: context.warnColor, fontSize: 12.5)),
            ),
          Row(children: [
            FilledButton(
              key: const ValueKey('asst_draft_save'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 38)),
              onPressed: m.complete ? onSave : onEdit,
              child: Text(m.complete ? 'Lưu' : 'Bổ sung'),
            ),
            if (m.complete) ...[
              const SizedBox(width: 8),
              OutlinedButton(
                  key: const ValueKey('asst_draft_edit'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
                  onPressed: onEdit,
                  child: const Text('Sửa')),
            ],
          ]),
        ],
      ]),
    );
  }

  static String _missing(List<TxDraft> ds) => [
        if (ds.any((d) => (d.amount ?? 0) <= 0)) 'số tiền',
        if (ds.any((d) => d.categoryId == null)) 'danh mục',
        if (ds.any((d) => d.walletId == null)) 'ví',
      ].join(', ');
}
