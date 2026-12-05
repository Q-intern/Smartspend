import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/images.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'ai_input_screen.dart';
import 'legal_screens.dart';
import 'tx_form_screen.dart';

/// UC21 (6.5): AI đọc ảnh hóa đơn hoặc ảnh chụp màn hình (Grab, Shopee, MoMo, chuyển khoản...) thành bản nháp giao dịch.
/// Ảnh được nén và xóa EXIF/GPS trên máy, gửi lên server (server gửi tiếp cho Gemini, không lưu ảnh).
/// Kết quả mở ở màn "Xem trước" để người dùng sửa rồi mới lưu; ảnh được đính kèm vào giao dịch đầu tiên.
class ScanImageScreen extends StatefulWidget {
  final Uint8List image;
  /// true: ảnh đã qua prepareImage (từ màn chụp); false: ảnh gốc (chia sẻ từ app khác).
  final bool prepared;
  const ScanImageScreen({super.key, required this.image, this.prepared = false});
  @override
  State<ScanImageScreen> createState() => _ScanImageScreenState();
}

class _ScanImageScreenState extends State<ScanImageScreen> {
  Uint8List? _img;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _img ??= widget.prepared ? widget.image : await prepareImage(widget.image);
      if (!mounted) return;
      if (_img == null) {
        setState(() => _error = 'Chỉ đọc được ảnh JPEG, PNG hoặc WebP.');
        return;
      }
      if (_img!.length > maxImageBytes) {
        setState(() => _error = 'Ảnh vượt quá 5 MB.');
        return;
      }
      setState(() {});
      if (!await ensureThirdPartyAiConsent(context, requireCurrentText: true) || !mounted) {
        if (mounted) setState(() => _error = 'Cần đồng ý dùng AI bên thứ ba thì AI mới đọc được ảnh. Bạn vẫn có thể nhập tay.');
        return;
      }
      final r = await context.read<ApiClient>().uploadBytes('/ai/scan', _img!);
      if (!mounted) return;
      final drafts = ((r['items'] as List?) ?? []).map((e) => TxDraft.fromJson(Map<String, dynamic>.from(e))).toList();
      final warnings = ((r['warnings'] as List?) ?? []).map((e) => '$e').toList();
      if (drafts.isEmpty) {
        setState(() => _error = warnings.isNotEmpty ? warnings.first : 'AI không thấy giao dịch nào trong ảnh.');
        return;
      }
      final merchant = r['merchant'] as String?;
      final total = (r['total'] as num?)?.toInt();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => AiPreviewScreen(
            drafts: drafts,
            images: [_img!],
            engine: r['engine'] as String?,
            remaining: r['remaining_today'],
            heading: [if (merchant != null) merchant, if (total != null) 'Tổng ${vnd(total)}'].join(' · '),
            warnings: warnings,
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : 'Không gửi được ảnh, kiểm tra mạng rồi thử lại.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _manual() {
    final img = _img;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => TxFormScreen(initialImages: img == null ? null : [img])),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('AI đọc ảnh')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: Image.memory(_img ?? widget.image, fit: BoxFit.contain),
            ),
          ),
          const SizedBox(height: 20),
          if (_busy)
            const Column(children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('AI đang đọc ảnh, khoảng 5–15 giây...', textAlign: TextAlign.center),
            ])
          else if (_error != null) ...[
            Text(_error!, key: const ValueKey('scan_error'), textAlign: TextAlign.center, style: TextStyle(color: context.expenseColor)),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _manual, icon: const Icon(Icons.edit_outlined), label: const Text('Nhập tay'))),
              const SizedBox(width: 12),
              Expanded(child: FilledButton.icon(onPressed: _run, icon: const Icon(Icons.refresh), label: const Text('Thử lại'))),
            ]),
          ],
          const SizedBox(height: 24),
          Row(children: [
            Icon(Icons.privacy_tip_outlined, size: 18, color: context.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Ảnh được thu nhỏ và xóa vị trí chụp trước khi gửi đi đọc. Máy chủ không lưu ảnh; ảnh chỉ được đính kèm nếu bạn lưu giao dịch.',
                style: TextStyle(color: context.muted, fontSize: 12.5),
              ),
            ),
          ]),
        ]),
      );
}
