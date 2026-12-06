import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../core/voice_input.dart';
import '../models/models.dart';
import '../state/app_data.dart';
import '../widgets/common.dart';
import '../widgets/tx_editor.dart';

/// 6.1 Nhập giao dịch bằng ngôn ngữ tự nhiên. App chỉ gửi câu lên server (không gọi thẳng AI).
class AiInputScreen extends StatefulWidget {
  /// true: mở màn hình là bắt đầu nghe giọng nói luôn.
  final bool startVoice;
  const AiInputScreen({super.key, this.startVoice = false});
  @override
  State<AiInputScreen> createState() => _AiInputScreenState();
}

class _AiInputScreenState extends State<AiInputScreen> {
  final _text = TextEditingController();
  static const _examples = ['trưa nay ăn phở 50k', 'cà phê 25k, gửi xe 5k', 'hôm qua đổ xăng 80 nghìn', 'nhận lương 15tr', 'tiền nhà 3 triệu rưỡi'];

  bool _listening = false;
  bool _voiceSent = false;

  @override
  void initState() {
    super.initState();
    if (widget.startVoice) WidgetsBinding.instance.addPostFrameCallback((_) => _toggleVoice());
  }

  @override
  void dispose() {
    if (_listening) VoiceInput.instance.stop();
    _text.dispose();
    super.dispose();
  }

  /// Nói xong (câu cuối) thì tự gửi phân tích; câu tạm thời hiện dần trong ô nhập để người dùng thấy máy đang nghe gì.
  Future<void> _toggleVoice() async {
    final voice = VoiceInput.instance;
    if (_listening) {
      await voice.stop();
      return;
    }
    FocusScope.of(context).unfocus();
    bool ok;
    try {
      ok = await voice.init();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      return showInfo(context, 'Không dùng được nhận giọng nói: máy chưa cấp quyền micro hoặc không có dịch vụ giọng nói. Bạn có thể gõ thay thế.');
    }
    setState(() {
      _listening = true;
      _voiceSent = false;
    });
    await voice.start(
      onText: (t, isFinal) {
        if (!mounted) return;
        setState(() => _text.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length)));
        if (isFinal && t.trim().isNotEmpty && !_voiceSent) {
          _voiceSent = true;
          _send();
        }
      },
      onDone: (error) {
        if (!mounted) return;
        setState(() => _listening = false);
        if (error != null && !_voiceSent) showInfo(context, voiceErrorMessage(error));
      },
    );
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    final api = context.read<ApiClient>();
    if (_listening) await VoiceInput.instance.stop();
    try {
      final r = await api.post('/ai/parse', {'text': t});
      final drafts = ((r['items'] as List?) ?? []).map((e) => TxDraft.fromJson(Map<String, dynamic>.from(e))).toList();
      if (!mounted) return;
      if (drafts.isEmpty) {
        showInfo(context, 'Chưa hiểu câu này, thử ghi rõ số tiền, vd "ăn phở 50k"');
        return;
      }
      Navigator.pushReplacement(context,
          MaterialPageRoute(builder: (_) => AiPreviewScreen(drafts: drafts, engine: r['engine'] as String?, remaining: r['remaining_today'])));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Nhập nhanh bằng AI')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(
            controller: _text,
            autofocus: !widget.startVoice,
            maxLength: 300,
            maxLines: 3,
            minLines: 2,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _send(),
            decoration: const InputDecoration(hintText: 'Gõ như nói chuyện, vd: trưa nay ăn phở 50k, cà phê 25k'),
          ),
          Center(
            child: Column(children: [
              IconButton.filled(
                key: const ValueKey('voice_btn'),
                tooltip: _listening ? 'Dừng nghe' : 'Nói để nhập',
                iconSize: 34,
                style: IconButton.styleFrom(
                  fixedSize: const Size(72, 72),
                  backgroundColor: _listening ? context.expenseColor : context.cs.primary,
                ),
                onPressed: _toggleVoice,
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
              ),
              const SizedBox(height: 6),
              Text(_listening ? 'Đang nghe... nói xong sẽ tự phân tích' : 'Bấm micro rồi nói, vd "trưa nay ăn phở năm mươi nghìn"',
                  textAlign: TextAlign.center, style: TextStyle(color: _listening ? context.expenseColor : context.muted, fontSize: 13)),
            ]),
          ),
          const SizedBox(height: 16),
          BusyButton(label: 'Phân tích', icon: Icons.auto_awesome, onPressed: _send),
          const SizedBox(height: 20),
          Text('Thử các câu:', style: TextStyle(color: context.muted)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in _examples)
              ActionChip(label: Text(e), onPressed: () => setState(() => _text.text = e)),
          ]),
          const SizedBox(height: 24),
          Row(children: [
            Icon(Icons.privacy_tip_outlined, size: 18, color: context.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                  'Chỉ câu bạn gõ (hoặc câu chữ nhận được từ giọng nói) cùng tên danh mục và ví được gửi đi phân tích. '
                  'Giọng nói do dịch vụ nhận giọng nói của điện thoại (Google/Apple) chuyển thành chữ; SmartSpend không ghi âm. '
                  'AI không tự lưu: bạn luôn xem và xác nhận trước.',
                  style: TextStyle(color: context.muted, fontSize: 12.5)),
            ),
          ]),
        ]),
      );
}

/// Bản xem trước: người dùng sửa nếu sai, có thể thêm ảnh, rồi xác nhận mới lưu (đi qua 4.1).
class AiPreviewScreen extends StatefulWidget {
  final List<TxDraft> drafts;
  final List<Uint8List>? images; // ảnh từ "chụp trước, nhập sau" gắn vào giao dịch đầu tiên
  final String? engine;
  final dynamic remaining;
  /// UC21: dòng tóm tắt ảnh (cửa hàng · tổng tiền) và các cảnh báo kiểm tra của server.
  final String? heading;
  final List<String> warnings;
  const AiPreviewScreen(
      {super.key, required this.drafts, this.images, this.engine, this.remaining, this.heading, this.warnings = const []});
  @override
  State<AiPreviewScreen> createState() => _AiPreviewScreenState();
}

class _AiPreviewScreenState extends State<AiPreviewScreen> {
  late final List<TxDraft> _drafts = [...widget.drafts];
  late final List<List<Uint8List>> _images = [
    for (var i = 0; i < widget.drafts.length; i++) i == 0 ? [...?widget.images] : <Uint8List>[]
  ];
  final Set<int> _saved = {};

  bool _valid(TxDraft d) => (d.amount ?? 0) > 0 && d.categoryId != null && d.walletId != null;

  Future<void> _saveAll() async {
    final pending = [for (var i = 0; i < _drafts.length; i++) if (!_saved.contains(i)) i];
    if (pending.any((i) => !_valid(_drafts[i]))) {
      setState(() {});
      return showInfo(context, 'Còn trường bị trống, hãy chọn giúp AI nhé');
    }
    final data = context.read<AppData>();
    var failedImgs = 0;
    try {
      for (final i in pending) {
        final (_, _, failed) = await data.createTx(_drafts[i], source: 'ai', images: _images[i]);
        failedImgs += failed;
        setState(() => _saved.add(i));
      }
      if (!mounted) return;
      // Trả về các bản nháp đã lưu để nơi mở màn này (vd khung trợ lý) biết những khoản nào đã được lưu.
      Navigator.pop(context, [for (final i in _saved) _drafts[i]]);
      showInfo(context,
          'Đã lưu ${pending.length} giao dịch${failedImgs > 0 ? ' · $failedImgs ảnh chưa tải lên (mở giao dịch để thử lại)' : ''}');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Xem trước (${_drafts.length})')),
        body: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
          if (widget.heading != null && widget.heading!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(widget.heading!, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
          for (final w in widget.warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.warning_amber_rounded, size: 18, color: context.warnColor),
                const SizedBox(width: 6),
                Expanded(child: Text(w, style: TextStyle(color: context.warnColor, fontSize: 13))),
              ]),
            ),
          if (widget.engine == 'basic')
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('Đang dùng bộ phân tích cơ bản (chưa kết nối AI). Kiểm tra kỹ trước khi lưu.',
                  style: TextStyle(color: context.warnColor, fontSize: 12.5)),
            ),
          for (var i = 0; i < _drafts.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: _saved.contains(i)
                      ? ListTile(leading: Icon(Icons.check_circle, color: context.incomeColor), title: const Text('Đã lưu'))
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Row(children: [
                            Text('Giao dịch ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            const Spacer(),
                            if (_drafts.length > 1)
                              IconButton(
                                tooltip: 'Bỏ giao dịch này',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => setState(() {
                                  _drafts.removeAt(i);
                                  _images.removeAt(i);
                                }),
                              ),
                          ]),
                          TxEditor(
                            key: ObjectKey(_drafts[i]),
                            draft: _drafts[i],
                            images: _images[i],
                            compact: true,
                            onChanged: () => setState(() {}),
                          ),
                        ]),
                ),
              ),
            ),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: BusyButton(
              label: _drafts.length > 1 ? 'Xác nhận lưu ${_drafts.length - _saved.length} giao dịch' : 'Xác nhận lưu',
              onPressed: _saveAll,
            ),
          ),
        ),
      );
}
