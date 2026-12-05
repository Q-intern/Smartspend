import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Nhận ảnh người dùng chia sẻ từ app khác ("Chia sẻ → SmartSpend", chỉ Android) cho UC21.
/// MainActivity đọc ảnh từ Intent ACTION_SEND rồi đưa sang Dart qua kênh "vn.smartspend/share":
/// - app được mở mới bằng lệnh chia sẻ: Dart tự lấy bằng "takeSharedImage" khi màn hình chính đã sẵn sàng (sau PIN);
/// - app đang chạy: MainActivity gọi "shared".
/// Ảnh đến khi chưa có màn hình nào nghe (đang khóa PIN) thì được giữ lại, mở khóa xong mới xử lý.
class ShareInbox {
  ShareInbox._();
  static final instance = ShareInbox._();

  static const _channel = MethodChannel('vn.smartspend/share');
  bool _wired = false;
  Uint8List? _pending;
  void Function(Uint8List image)? _listener;

  bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void _deliver(Uint8List bytes) {
    final l = _listener;
    if (l == null) {
      _pending = bytes;
    } else {
      l(bytes);
    }
  }

  /// Màn hình chính gọi khi đã mở khóa; [onImage] nhận ảnh gốc (chưa nén).
  Future<void> attach(void Function(Uint8List image) onImage) async {
    _listener = onImage;
    final p = _pending;
    _pending = null;
    if (p != null) onImage(p);
    if (!_isAndroid) return;
    if (!_wired) {
      _wired = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'shared' && call.arguments is Uint8List) _deliver(call.arguments as Uint8List);
        return null;
      });
    }
    try {
      final first = await _channel.invokeMethod<Uint8List>('takeSharedImage');
      if (first != null) _deliver(first);
    } catch (_) {}
  }

  void detach(void Function(Uint8List image) onImage) {
    if (identical(_listener, onImage)) _listener = null;
  }

  @visibleForTesting
  void debugReceive(Uint8List bytes) => _deliver(bytes);
}
