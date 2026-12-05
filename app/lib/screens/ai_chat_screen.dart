import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../state/app_data.dart';
import '../widgets/common.dart';
import 'ai_screen.dart' show maskMoneyText;

/// UC20 Hỏi AI về chi tiêu của mình.
/// AI chỉ hiểu câu hỏi; con số do server tự tính trên dữ liệu thật. Cuộc trò chuyện chỉ nằm trong
/// bộ nhớ của màn hình này: đóng màn hình là mất, không lưu lên server hay vào máy.
/// App giữ "ngữ cảnh" của câu trả lời trước (loại câu hỏi, kỳ, danh mục, ví) và gửi kèm câu sau,
/// nhờ vậy hỏi tiếp kiểu "còn tháng trước thì sao?" vẫn hiểu.
class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key});
  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class ChatMessage {
  final bool fromUser;
  final String text;

  /// Nguồn hiểu câu hỏi: 'gemini' hoặc 'basic' (bộ quy tắc). Null với tin của người dùng hoặc tin báo lỗi.
  final String? engine;
  const ChatMessage(this.fromUser, this.text, [this.engine]);
}

class _AiChatScreenState extends State<AiChatScreen> {
  static const suggestions = [
    'Tháng này tôi chi bao nhiêu?',
    'So với tháng trước thế nào?',
    'Tôi tiêu nhiều nhất vào đâu?',
    'Khoản chi lớn nhất tuần này?',
    'Tháng này tôi dư bao nhiêu?',
    'Ngân sách còn bao nhiêu?',
    'Số dư các ví',
  ];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <ChatMessage>[];
  bool _sending = false;
  int? _remaining;
  Map<String, dynamic>? _context;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    final q = text.trim();
    if (q.isEmpty || _sending) return;
    if (q.length > 300) return showInfo(context, 'Câu hỏi tối đa 300 ký tự.');
    setState(() {
      _messages.add(ChatMessage(true, q));
      _sending = true;
      _input.clear();
    });
    _toBottom();
    try {
      final r = await context.read<ApiClient>().post('/ai/chat', {'question': q, if (_context != null) 'context': _context});
      if (!mounted) return;
      setState(() {
        _messages.add(ChatMessage(false, '${r['answer']}', r['engine'] as String?));
        final c = r['context'];
        _context = c is Map ? Map<String, dynamic>.from(c) : null;
        _remaining = (r['remaining_today'] as num?)?.toInt();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _messages.add(ChatMessage(false, e.message)));
    } catch (e) {
      if (mounted) setState(() => _messages.add(ChatMessage(false, 'Không gửi được câu hỏi. Hãy kiểm tra kết nối và thử lại.')));
    } finally {
      if (mounted) setState(() => _sending = false);
      _toBottom();
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hide = context.select<AppData, bool>((d) => d.hideAmounts);
    return Scaffold(
      appBar: AppBar(title: const Text('Hỏi AI về chi tiêu'), actions: [
        if (_messages.isNotEmpty)
          IconButton(
            tooltip: 'Cuộc trò chuyện mới',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _sending
                ? null
                : () => setState(() {
                      _messages.clear();
                      _context = null;
                    }),
          ),
      ]),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              children: [
                _Bubble(
                  fromUser: false,
                  text: 'Chào bạn! Hãy hỏi về chi tiêu của bạn, ví dụ "Tháng này tôi chi bao nhiêu cho Ăn uống?", '
                      'rồi hỏi tiếp "còn tháng trước thì sao?". Số liệu được tính trực tiếp từ giao dịch của bạn.',
                ),
                for (final m in _messages)
                  _Bubble(fromUser: m.fromUser, text: hide && !m.fromUser ? maskMoneyText(m.text) : m.text, engine: m.engine),
                if (_sending)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                  ),
                if (_messages.isEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Gợi ý câu hỏi', style: TextStyle(color: context.muted, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final s in suggestions) ActionChip(label: Text(s), onPressed: () => _send(s)),
                  ]),
                ],
              ],
            ),
          ),
          if (hide)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('Số tiền đang được ẩn. Tắt "Ẩn số tiền" để xem.', style: TextStyle(color: context.muted, fontSize: 12)),
            ),
          if (_remaining != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('Còn $_remaining câu hỏi hôm nay', style: TextStyle(color: context.muted, fontSize: 12)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  onSubmitted: _send,
                  decoration: const InputDecoration(hintText: 'Nhập câu hỏi…', counterText: ''),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Gửi',
                onPressed: _sending ? null : () => _send(_input.text),
                icon: const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final bool fromUser;
  final String text;
  final String? engine;
  const _Bubble({required this.fromUser, required this.text, this.engine});
  @override
  Widget build(BuildContext context) {
    final bg = fromUser ? context.cs.primary : context.cs.surface;
    final fg = fromUser ? context.cs.onPrimary : context.cs.onSurface;
    return Align(
      alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: fromUser ? null : Border.all(color: Theme.of(context).dividerTheme.color ?? context.muted, width: 1.2),
        ),
        // Văn bản thuần, không render HTML/Markdown.
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          SelectableText(text, style: TextStyle(color: fg, height: 1.35)),
          if (engine != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(engine == 'gemini' ? '✦ Hiểu câu hỏi bằng Gemini · số liệu do máy chủ tính' : 'Hiểu câu hỏi bằng bộ quy tắc · số liệu do máy chủ tính',
                  style: TextStyle(color: context.muted, fontSize: 11)),
            ),
        ]),
      ),
    );
  }
}
