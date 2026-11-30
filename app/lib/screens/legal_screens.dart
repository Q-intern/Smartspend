import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/legal_config.dart';
import '../core/theme.dart';
import '../state/app_data.dart';
import '../state/session.dart';
import '../widgets/common.dart';

enum LegalDocKind {
  terms('Điều khoản sử dụng'),
  privacy('Chính sách chia sẻ và bảo vệ dữ liệu cá nhân');

  final String title;
  const LegalDocKind(this.title);
}

void openLegalDoc(BuildContext context, LegalDocKind kind) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => LegalDocumentScreen(kind: kind)),
  );
}

/// Khung "Trước khi đồng ý" (4-5 dòng ngắn gọn, đúng dữ liệu thật từ data-inventory.md - A4-a).
class BeforeConsentCard extends StatelessWidget {
  const BeforeConsentCard({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('before_consent_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.primary.withValues(alpha: 0.28)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.verified_user_outlined, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Text(
            'Trước khi bạn đồng ý',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ]),
        const SizedBox(height: 8),
        _RichTokenText(
          '• Chúng tôi lưu họ tên, email, số điện thoại và dữ liệu thu chi, ví, ngân sách bạn tự nhập để cung cấp ứng dụng.\n'
          '• Dữ liệu giao dịch tài chính cá nhân có thể là dữ liệu cá nhân nhạy cảm và được bảo vệ ở mức cao hơn (mật khẩu, mã PIN chỉ lưu dạng băm).\n'
          '• Dữ liệu được xử lý trên hạ tầng đám mây đặt ngoài Việt Nam (Render và Supabase tại Singapore/Hoa Kỳ); AI bên thứ ba (Google Gemini) và thông báo đẩy (Firebase) mặc định tắt cho tới khi bạn đồng ý riêng.\n'
          '• Chúng tôi không bán dữ liệu của bạn. Bạn có thể xem, sửa, yêu cầu xóa dữ liệu và rút lại đồng ý bất cứ lúc nào ở Cài đặt hoặc qua ${LegalConfig.contactEmail}.',
          baseStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13.5, height: 1.45),
        ),
      ]),
    );
  }
}

/// Liên kết nhanh dưới chân màn hình đăng nhập (A3).
class LegalFooterLinks extends StatelessWidget {
  const LegalFooterLinks({super.key});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: context.cs.primary,
      fontSize: 13,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.underline,
    );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => openLegalDoc(context, LegalDocKind.terms),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text('Điều khoản sử dụng', style: style),
          ),
        ),
        Text('·', style: TextStyle(color: context.muted)),
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => openLegalDoc(context, LegalDocKind.privacy),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text('Chính sách chia sẻ và bảo vệ dữ liệu cá nhân', style: style),
          ),
        ),
      ],
    );
  }
}

/// Màn hình hiển thị văn bản pháp lý đóng gói sẵn trong ứng dụng (xem được offline & trước đăng nhập - A3):
/// - Dòng phiên bản & ngày hiệu lực ở đầu.
/// - Mục lục nhảy thẳng tới từng mục.
/// - Bảng cuộn ngang gọn trên màn hẹp, chữ >= 14sp co giãn theo hệ thống, chọn & sao chép được.
/// - Token `[CẦN ĐIỀN: ...]` tự tô đỏ ở bản debug.
class LegalDocumentScreen extends StatefulWidget {
  final LegalDocKind kind;
  const LegalDocumentScreen({super.key, required this.kind});

  @override
  State<LegalDocumentScreen> createState() => _LegalDocumentScreenState();
}

class _SectionEntry {
  final String title;
  final GlobalKey key;
  _SectionEntry(this.title) : key = GlobalKey();
}

class _LegalDocumentScreenState extends State<LegalDocumentScreen> {
  String? _content;
  String? _error;
  List<_SectionEntry> _sections = [];
  bool _tocExpanded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = widget.kind == LegalDocKind.terms
          ? await LegalConfig.loadTerms()
          : await LegalConfig.loadPrivacy();
      final secs = <_SectionEntry>[];
      for (final line in raw.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.startsWith('## ')) {
          secs.add(_SectionEntry(trimmed.substring(3).trim()));
        }
      }
      if (!mounted) return;
      setState(() {
        _content = raw;
        _sections = secs;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _jumpTo(_SectionEntry sec) {
    final ctx = sec.key.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _showTocSheet() {
    if (_sections.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.72),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Text('Mục lục', style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: _sections.length,
                itemBuilder: (_, i) {
                  final s = _sections[i];
                  return ListTile(
                    dense: true,
                    title: Text(s.title, style: const TextStyle(fontSize: 14.5)),
                    trailing: const Icon(Icons.chevron_right, size: 18),
                    onTap: () {
                      Navigator.pop(c);
                      _jumpTo(s);
                    },
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _copyAll() async {
    final text = _content;
    if (text == null) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showInfo(context, 'Đã sao chép toàn bộ nội dung văn bản');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.kind.title),
        actions: [
          if (_sections.isNotEmpty)
            IconButton(
              tooltip: 'Mục lục',
              icon: const Icon(Icons.toc_rounded),
              onPressed: _showTocSheet,
            ),
          if (_content != null)
            IconButton(
              tooltip: 'Sao chép văn bản',
              icon: const Icon(Icons.copy_all_outlined),
              onPressed: _copyAll,
            ),
        ],
      ),
      body: SafeArea(
        child: _error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Không tải được văn bản: $_error')))
            : _content == null
                ? const Center(child: CircularProgressIndicator())
                : SelectionArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 36),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_sections.isNotEmpty) _buildInlineToc(context),
                              const SizedBox(height: 8),
                              _LegalMarkdownView(markdown: _content!, sections: _sections),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }

  Widget _buildInlineToc(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _tocExpanded = !_tocExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Icon(Icons.format_list_numbered_rounded, size: 20, color: context.cs.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Mục lục (${_sections.length} mục) — chạm để nhảy nhanh',
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(_tocExpanded ? Icons.expand_less : Icons.expand_more),
              ]),
            ),
          ),
          if (_tocExpanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  for (final s in _sections)
                    InkWell(
                      onTap: () => _jumpTo(s),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            s.title,
                            style: TextStyle(fontSize: 14, color: context.cs.primary, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LegalMarkdownView extends StatelessWidget {
  final String markdown;
  final List<_SectionEntry> sections;

  const _LegalMarkdownView({required this.markdown, required this.sections});

  @override
  Widget build(BuildContext context) {
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    final widgets = <Widget>[];
    var secIndex = 0;
    var i = 0;

    final bodyStyle = Theme.of(context).textTheme.bodyMedium!.copyWith(
          fontSize: 14.5,
          height: 1.55,
        );

    while (i < lines.length) {
      final raw = lines[i];
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        i++;
        continue;
      }

      // H1: Tiêu đề chính văn bản
      if (trimmed.startsWith('# ')) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _RichTokenText(
            trimmed.substring(2).trim(),
            baseStyle: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ));
        i++;
        continue;
      }

      // Dòng phiên bản & hiệu lực
      if (trimmed.startsWith('Phiên bản ')) {
        widgets.add(Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(10),
          ),
          child: _RichTokenText(
            trimmed,
            baseStyle: bodyStyle.copyWith(fontWeight: FontWeight.w600, fontSize: 14),
          ),
        ));
        i++;
        continue;
      }

      // H2: Mục đánh số (có GlobalKey cho Mục lục)
      if (trimmed.startsWith('## ')) {
        final key = secIndex < sections.length ? sections[secIndex++].key : null;
        widgets.add(Padding(
          key: key,
          padding: const EdgeInsets.only(top: 18, bottom: 8),
          child: _RichTokenText(
            trimmed.substring(3).trim(),
            baseStyle: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ));
        i++;
        continue;
      }

      // H3: Tiểu mục
      if (trimmed.startsWith('### ')) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: _RichTokenText(
            trimmed.substring(4).trim(),
            baseStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ));
        i++;
        continue;
      }

      // Khung Tóm tắt (Blockquote > ...)
      if (trimmed.startsWith('>')) {
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          quoteLines.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        widgets.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.cs.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border(left: BorderSide(color: context.cs.primary, width: 4)),
          ),
          child: _RichTokenText(
            quoteLines.join('\n'),
            baseStyle: bodyStyle.copyWith(fontSize: 14),
          ),
        ));
        continue;
      }

      // Bảng Markdown (| ... |) -> hiển thị cuộn ngang gọn trên màn hình hẹp
      if (trimmed.startsWith('|') && trimmed.endsWith('|')) {
        final tableLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          tableLines.add(lines[i].trim());
          i++;
        }
        widgets.add(_buildMarkdownTable(context, tableLines, bodyStyle));
        continue;
      }

      // Danh sách đầu dòng (- ... hoặc 1. ...)
      final bulletMatch = RegExp(r'^(-|\d+\.)\s+(.*)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        final marker = bulletMatch.group(1)! == '-' ? '•' : bulletMatch.group(1)!;
        final itemText = bulletMatch.group(2)!;
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 6, left: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: marker == '•' ? 18 : 26,
              child: Text(marker, style: bodyStyle.copyWith(fontWeight: FontWeight.w700)),
            ),
            Expanded(child: _RichTokenText(itemText, baseStyle: bodyStyle)),
          ]),
        ));
        i++;
        continue;
      }

      // Đoạn văn thông thường
      final para = <String>[];
      while (i < lines.length) {
        final cur = lines[i].trim();
        if (cur.isEmpty ||
            cur.startsWith('#') ||
            cur.startsWith('>') ||
            cur.startsWith('|') ||
            RegExp(r'^(-|\d+\.)\s+').hasMatch(cur)) {
          break;
        }
        para.add(cur);
        i++;
      }
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _RichTokenText(para.join(' '), baseStyle: bodyStyle),
      ));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: widgets);
  }

  Widget _buildMarkdownTable(BuildContext context, List<String> rawRows, TextStyle bodyStyle) {
    List<String> splitRow(String line) {
      final inner = line.substring(1, line.length - 1);
      return inner.split('|').map((c) => c.trim()).toList();
    }

    final parsed = <List<String>>[];
    for (final r in rawRows) {
      final cells = splitRow(r);
      final isSeparator = cells.every((c) => RegExp(r'^:?-+:?$').hasMatch(c));
      if (!isSeparator) parsed.add(cells);
    }
    if (parsed.isEmpty) return const SizedBox.shrink();

    final colCount = parsed.first.length;
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: cs.outlineVariant),
              borderRadius: BorderRadius.circular(10),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                border: TableBorder.symmetric(inside: BorderSide(color: cs.outlineVariant, width: 0.8)),
                children: [
                  for (var r = 0; r < parsed.length; r++)
                    TableRow(
                      decoration: r == 0
                          ? BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.75))
                          : null,
                      children: [
                        for (var c = 0; c < colCount; c++)
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 110, maxWidth: 260),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: _RichTokenText(
                                c < parsed[r].length ? parsed[r][c] : '',
                                baseStyle: r == 0
                                    ? bodyStyle.copyWith(fontWeight: FontWeight.w700, fontSize: 14)
                                    : bodyStyle.copyWith(fontSize: 14),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hiển thị đoạn văn có in đậm `**...**`, in nghiêng `*...*`, mã `` `...` ``
/// và tự động TÔ ĐỎ các token `[CẦN ĐIỀN: ...]` khi chạy ở bản debug (A3).
class _RichTokenText extends StatelessWidget {
  final String text;
  final TextStyle? baseStyle;

  const _RichTokenText(this.text, {this.baseStyle});

  @override
  Widget build(BuildContext context) {
    final style = baseStyle ?? Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: 14.5);
    final tokenPattern = RegExp(r'(\[CẦN ĐIỀN:[^\]]+\]|\*\*[^*]+\*\*|`[^`]+`|\*[^*\n]+\*)');
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final m in tokenPattern.allMatches(text)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      final hit = m.group(0)!;
      if (hit.startsWith('[CẦN ĐIỀN:')) {
        spans.add(TextSpan(
          text: hit,
          style: kDebugMode
              ? style.copyWith(
                  color: const Color(0xFFC62828),
                  backgroundColor: const Color(0x22C62828),
                  fontWeight: FontWeight.w700,
                )
              : style.copyWith(fontWeight: FontWeight.w600),
        ));
      } else if (hit.startsWith('**') && hit.endsWith('**')) {
        spans.add(TextSpan(
          text: hit.substring(2, hit.length - 2),
          style: style.copyWith(fontWeight: FontWeight.w700),
        ));
      } else if (hit.startsWith('`') && hit.endsWith('`')) {
        spans.add(TextSpan(
          text: hit.substring(1, hit.length - 1),
          style: style.copyWith(
            fontFamily: 'monospace',
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          ),
        ));
      } else if (hit.startsWith('*') && hit.endsWith('*')) {
        spans.add(TextSpan(
          text: hit.substring(1, hit.length - 1),
          style: style.copyWith(fontStyle: FontStyle.italic),
        ));
      }
      cursor = m.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return Text.rich(TextSpan(style: style, children: spans));
  }
}

/// Màn hình Cổng đồng ý (A4-e): hiển thị sau khi đăng nhập + nhập đúng PIN
/// đối với tài khoản cũ chưa có bản ghi đồng ý hoặc phiên bản thấp hơn MIN_CONSENT_VERSION.
class ConsentGateScreen extends StatefulWidget {
  const ConsentGateScreen({super.key});

  @override
  State<ConsentGateScreen> createState() => _ConsentGateScreenState();
}

class _ConsentGateScreenState extends State<ConsentGateScreen> {
  bool _agreedDocs = false;
  bool _confirmedAge = false;
  bool _saving = false;
  String? _error;

  late final TapGestureRecognizer _termsTap;
  late final TapGestureRecognizer _privacyTap;

  @override
  void initState() {
    super.initState();
    _termsTap = TapGestureRecognizer()..onTap = () => openLegalDoc(context, LegalDocKind.terms);
    _privacyTap = TapGestureRecognizer()..onTap = () => openLegalDoc(context, LegalDocKind.privacy);
  }

  @override
  void dispose() {
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  Future<void> _accept() async {
    if (!_agreedDocs || !_confirmedAge) {
      setState(() {
        _error = !_agreedDocs
            ? 'Bạn cần đồng ý với Điều khoản sử dụng và Chính sách bảo vệ dữ liệu cá nhân để tiếp tục'
            : 'Bạn cần xác nhận mình từ đủ ${LegalConfig.minAge} tuổi trở lên để tiếp tục';
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final sha = await LegalConfig.loadCombinedDocSha256();
      if (!mounted) return;
      await context.read<Session>().completeConsentGate(
            legalVersion: LegalConfig.legalVersion,
            docSha256: sha,
            appVersion: LegalConfig.appVersion,
            locale: 'vi',
            minAge: LegalConfig.minAge,
          );
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _decline() async {
    final s = context.read<Session>();
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Không đồng ý và đăng xuất?'),
        content: Text(
          'Nếu chưa đồng ý với Điều khoản sử dụng và Chính sách chia sẻ và bảo vệ dữ liệu cá nhân hiện hành, '
          'ứng dụng sẽ đăng xuất phiên hiện tại.\n\n'
          'Nếu bạn muốn yêu cầu cung cấp bản sao dữ liệu hoặc xóa tài khoản và toàn bộ dữ liệu cá nhân, '
          'vui lòng gửi yêu cầu tới: ${LegalConfig.contactEmail}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Quay lại xem')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.expenseColor),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Đăng xuất'),
          ),
        ],
      ),
    );
    if (shouldLogout == true) {
      await s.logout(message: 'Bạn đã từ chối cập nhật điều khoản. Liên hệ ${LegalConfig.contactEmail} nếu cần xóa dữ liệu.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkStyle = TextStyle(
      color: context.cs.primary,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Xác nhận điều khoản & dữ liệu')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(
                  'Cập nhật Điều khoản và Chính sách bảo vệ dữ liệu cá nhân',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  'Phiên bản ${LegalConfig.legalVersion} · Vui lòng xem kỹ tóm tắt và xác nhận trước khi tiếp tục sử dụng SmartSpend.',
                  style: TextStyle(color: context.muted, fontSize: 14),
                ),
                const SizedBox(height: 16),
                const BeforeConsentCard(),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Checkbox(
                        key: const ValueKey('gate_terms_checkbox'),
                        value: _agreedDocs,
                        onChanged: (v) => setState(() {
                          _agreedDocs = v ?? false;
                          _error = null;
                        }),
                      ),
                    ),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
                          children: [
                            const TextSpan(text: 'Tôi đã đọc và đồng ý với '),
                            TextSpan(text: 'Điều khoản sử dụng', style: linkStyle, recognizer: _termsTap),
                            const TextSpan(text: ' và '),
                            TextSpan(
                              text: 'Chính sách chia sẻ và bảo vệ dữ liệu cá nhân',
                              style: linkStyle,
                              recognizer: _privacyTap,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Checkbox(
                        key: const ValueKey('gate_age_checkbox'),
                        value: _confirmedAge,
                        onChanged: (v) => setState(() {
                          _confirmedAge = v ?? false;
                          _error = null;
                        }),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _confirmedAge = !_confirmedAge;
                          _error = null;
                        }),
                        child: Text(
                          'Tôi xác nhận mình từ đủ ${LegalConfig.minAge} tuổi trở lên',
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(_error!, style: TextStyle(color: context.expenseColor, fontWeight: FontWeight.w500)),
                  ),
                const SizedBox(height: 14),
                BusyButton(
                  key: const ValueKey('gate_accept_button'),
                  label: 'Đồng ý và tiếp tục',
                  onPressed: _saving ? null : _accept,
                ),
                const SizedBox(height: 8),
                TextButton(
                  key: const ValueKey('gate_decline_button'),
                  onPressed: _saving ? null : _decline,
                  child: const Text('Không đồng ý'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hộp thoại xin sự đồng ý riêng lần đầu trước khi sử dụng tính năng gửi dữ liệu sang AI bên thứ ba (A4-c).
/// Trả về `true` nếu người dùng đã đồng ý (hoặc vừa bấm "Đồng ý và dùng"), `false` nếu chọn "Không dùng".
Future<bool> ensureThirdPartyAiConsent(BuildContext context) async {
  final d = context.read<AppData>();
  if (d.settings['ai_third_party_enabled'] == true) return true;

  final chosen = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.auto_awesome_outlined),
      title: const Text('Đồng ý sử dụng AI bên thứ ba?'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              LegalConfig.aiConsentDisclosureText,
              style: TextStyle(fontSize: 14, height: 1.45),
            ),
            const SizedBox(height: 10),
            Text(
              'Bạn có thể rút lại sự đồng ý bất cứ lúc nào tại Cài đặt → Quyền riêng tư và dữ liệu.',
              style: TextStyle(fontSize: 13, color: Theme.of(c).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('ai_consent_decline_btn'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Không dùng'),
        ),
        FilledButton(
          key: const ValueKey('ai_consent_accept_btn'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Đồng ý và dùng'),
        ),
      ],
    ),
  );

  if (chosen != true || !context.mounted) {
    if (chosen == false && context.mounted) {
      showInfo(
        context,
        'Đã giữ tắt AI bên thứ ba. Các tính năng ghi chép ví, giao dịch và ngân sách khác vẫn hoạt động bình thường.',
      );
    }
    return false;
  }

  try {
    await context.read<ApiClient>().post('/consents', {
      'purpose': 'third_party_ai',
      'granted': true,
      'legal_version': LegalConfig.legalVersion,
      'doc_sha256': LegalConfig.aiConsentDocSha256,
      'app_version': LegalConfig.appVersion,
      'locale': 'vi',
      'source': 'ai_prompt',
    });
    d.applyLocalSetting('ai_third_party_enabled', true);
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

/// Màn hình Cài đặt → "Quyền riêng tư và dữ liệu" (A4-f):
/// - Hiển thị phiên bản & thời điểm đã đồng ý + liên kết 2 văn bản.
/// - Công tắc độc lập cho các mục đích tùy chọn (AI bên thứ ba & Thông báo đẩy qua Firebase).
/// - Xem/chỉnh sửa họ tên hồ sơ.
/// - Gửi yêu cầu cung cấp dữ liệu / xóa tài khoản qua email hỗ trợ (mở mailto hoặc sao chép sẵn).
class PrivacyAndDataScreen extends StatefulWidget {
  const PrivacyAndDataScreen({super.key});

  @override
  State<PrivacyAndDataScreen> createState() => _PrivacyAndDataScreenState();
}

class _PrivacyAndDataScreenState extends State<PrivacyAndDataScreen> {
  static const _nativeChannel = MethodChannel('vn.smartspend/notify');
  bool _busyAi = false;
  bool _busyPush = false;

  String _formatAcceptedTime(Object? raw) {
    if (raw is! String || raw.isEmpty) return 'Chưa ghi nhận';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return raw;
    return DateFormat('HH:mm · dd/MM/yyyy').format(dt);
  }

  Future<void> _toggleOptionalPurpose({
    required String purpose,
    required bool granted,
    required String sha256Doc,
  }) async {
    setState(() {
      if (purpose == 'third_party_ai') _busyAi = true;
      if (purpose == 'push_notifications') _busyPush = true;
    });
    final api = context.read<ApiClient>();
    final d = context.read<AppData>();
    final s = context.read<Session>();
    try {
      await api.post('/consents', {
        'purpose': purpose,
        'granted': granted,
        'legal_version': LegalConfig.legalVersion,
        'doc_sha256': sha256Doc,
        'app_version': LegalConfig.appVersion,
        'locale': 'vi',
        'source': 'settings',
      });
      if (purpose == 'third_party_ai') {
        d.applyLocalSetting('ai_third_party_enabled', granted);
      } else if (purpose == 'push_notifications') {
        d.applyLocalSetting('push_notifications_enabled', granted);
        s.push.consentGranted = granted;
        if (granted) {
          await s.push.register();
        } else {
          await s.push.unregister();
        }
      }
      if (mounted) {
        showInfo(context, granted ? 'Đã lưu sự đồng ý của bạn' : 'Đã rút lại sự đồng ý');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        setState(() {
          _busyAi = false;
          _busyPush = false;
        });
      }
    }
  }

  Future<void> _editProfileName(String currentName) async {
    final ctrl = TextEditingController(text: currentName);
    final newName = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Chỉnh sửa họ tên'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 100,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Họ tên'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Hủy')),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctrl.text.trim()),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName == null || newName.isEmpty || newName == currentName || !mounted) return;
    try {
      final res = await context.read<ApiClient>().patch('/me', {'full_name': newName});
      if (!mounted) return;
      final d = context.read<AppData>();
      d.applyUpdatedMe(Map<String, dynamic>.from(res as Map));
      showInfo(context, 'Đã cập nhật họ tên');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _sendDataRequestEmail({required bool isDeleteAccount}) async {
    final d = context.read<AppData>();
    final userEmail = (d.me?['email'] as String?) ?? '';
    final targetEmail = LegalConfig.hasRealContactEmail ? LegalConfig.rawContactEmail.trim() : '';
    final subject = isDeleteAccount
        ? '[SmartSpend] Yêu cầu xóa tài khoản và dữ liệu cá nhân'
        : '[SmartSpend] Yêu cầu cung cấp bản sao dữ liệu cá nhân';
    final body = [
      'Kính gửi Bộ phận Bảo vệ dữ liệu cá nhân SmartSpend,',
      '',
      isDeleteAccount
          ? 'Tôi gửi email này để yêu cầu XÓA TÀI KHOẢN và toàn bộ dữ liệu cá nhân gắn với tài khoản của tôi trên hệ thống SmartSpend.'
          : 'Tôi gửi email này để yêu cầu CUNG CẤP BẢN SAO dữ liệu cá nhân gắn với tài khoản của tôi trên hệ thống SmartSpend.',
      'Email tài khoản đăng ký: $userEmail',
      'Họ tên trên tài khoản: ${d.me?['full_name'] ?? ''}',
      '',
      'Trân trọng.',
    ].join('\n');

    var launched = false;
    if (targetEmail.isNotEmpty && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final mailtoUri = Uri(
        scheme: 'mailto',
        path: targetEmail,
        queryParameters: {'subject': subject, 'body': body},
      ).toString();
      try {
        launched = (await _nativeChannel.invokeMethod<bool>('openMailto', {'uri': mailtoUri})) == true;
      } catch (_) {
        launched = false;
      }
    }
    if (launched || !mounted) return;

    await Clipboard.setData(ClipboardData(
      text: 'Tới: ${LegalConfig.contactEmail}\nTiêu đề: $subject\n\n$body',
    ));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(isDeleteAccount ? 'Yêu cầu xóa tài khoản qua email' : 'Yêu cầu xuất dữ liệu qua email'),
        content: SingleChildScrollView(
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Đã sao chép sẵn nội dung yêu cầu vào bộ nhớ tạm. Vui lòng gửi từ hộp thư email đã đăng ký tới:',
                  style: TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                _RichTokenText(
                  LegalConfig.contactEmail,
                  baseStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                const SizedBox(height: 12),
                Text('Tiêu đề: $subject', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 6),
                Text(body, style: const TextStyle(fontSize: 13.5)),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Đã hiểu')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = context.watch<AppData>();
    final me = d.me ?? const <String, dynamic>{};
    final st = d.settings;
    final aiOn = st['ai_third_party_enabled'] == true;
    final pushOn = st['push_notifications_enabled'] == true;
    final acceptedVer = (me['terms_version'] as String?) ?? LegalConfig.legalVersion;
    final acceptedAt = _formatAcceptedTime(me['terms_accepted_at']);

    return Scaffold(
      appBar: AppBar(title: const Text('Quyền riêng tư và dữ liệu')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          const SectionTitle('Bằng chứng đồng ý hiện hành'),
          Card(
            child: Column(children: [
              ListTile(
                leading: Icon(Icons.verified_outlined, color: context.cs.primary),
                title: Text('Phiên bản văn bản: $acceptedVer'),
                subtitle: Text('Thời điểm đồng ý: $acceptedAt\nXác nhận độ tuổi: Từ đủ ${LegalConfig.minAge} tuổi trở lên'),
                isThreeLine: true,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Điều khoản sử dụng'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openLegalDoc(context, LegalDocKind.terms),
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Chính sách chia sẻ và bảo vệ dữ liệu cá nhân'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openLegalDoc(context, LegalDocKind.privacy),
              ),
            ]),
          ),
          const SectionTitle('Mục đích tùy chọn (mặc định tắt)'),
          Card(
            child: Column(children: [
              SwitchListTile(
                key: const ValueKey('privacy_ai_switch'),
                secondary: const Icon(Icons.auto_awesome_outlined),
                title: const Text('Xử lý bằng AI bên thứ ba (Google Gemini)'),
                subtitle: const Text(
                  'Chỉ gửi câu nhập nhanh kèm tên danh mục/ví hoặc thống kê tổng hợp sang Google LLC (ngoài Việt Nam). '
                  'Khi tắt, ứng dụng dùng bộ phân tích quy tắc nội bộ trên máy chủ.',
                ),
                value: aiOn,
                onChanged: _busyAi
                    ? null
                    : (v) => _toggleOptionalPurpose(
                          purpose: 'third_party_ai',
                          granted: v,
                          sha256Doc: LegalConfig.aiConsentDocSha256,
                        ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('privacy_push_switch'),
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('Thông báo đẩy qua Firebase (Google)'),
                subtitle: const Text(
                  'Khởi tạo Firebase Cloud Messaging và gửi mã thiết bị nhận cảnh báo ngân sách (không chứa số tiền). '
                  'Khi tắt, không khởi tạo SDK và vẫn xem được cảnh báo trong ứng dụng.',
                ),
                value: pushOn,
                onChanged: _busyPush
                    ? null
                    : (v) => _toggleOptionalPurpose(
                          purpose: 'push_notifications',
                          granted: v,
                          sha256Doc: LegalConfig.pushConsentDocSha256,
                        ),
              ),
            ]),
          ),
          const SectionTitle('Hồ sơ dữ liệu của bạn'),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text((me['full_name'] as String?) ?? ''),
                subtitle: Text([
                  if ((me['email'] as String?)?.isNotEmpty == true) 'Email: ${me['email']}',
                  if ((me['phone'] as String?)?.isNotEmpty == true) 'SĐT: ${me['phone']}',
                ].join('\n')),
                isThreeLine: true,
                trailing: TextButton(
                  onPressed: () => _editProfileName((me['full_name'] as String?) ?? ''),
                  child: const Text('Sửa tên'),
                ),
              ),
            ]),
          ),
          const SectionTitle('Yêu cầu cung cấp hoặc xóa dữ liệu'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(
                  'Bạn có quyền yêu cầu cung cấp bản sao dữ liệu cá nhân (giải quyết trong 10–15 ngày) '
                  'hoặc yêu cầu xóa tài khoản kèm toàn bộ dữ liệu trên máy chủ (giải quyết trong 20–30 ngày) '
                  'bằng cách gửi yêu cầu tới đầu mối bảo vệ dữ liệu cá nhân:',
                  style: TextStyle(color: context.muted, fontSize: 13.5, height: 1.45),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('request_export_email_btn'),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Gửi yêu cầu cung cấp dữ liệu qua email'),
                  onPressed: () => _sendDataRequestEmail(isDeleteAccount: false),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('request_delete_email_btn'),
                  style: OutlinedButton.styleFrom(foregroundColor: context.expenseColor),
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: const Text('Gửi yêu cầu xóa tài khoản qua email'),
                  onPressed: () => _sendDataRequestEmail(isDeleteAccount: true),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
