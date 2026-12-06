import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Nhập giao dịch bằng giọng nói (UC11): dùng dịch vụ nhận dạng giọng nói có sẵn của hệ điều hành
/// (Google trên Android, Apple trên iPhone) để chuyển lời nói thành chữ. App không ghi âm, không lưu giọng nói;
/// chỉ câu chữ nhận được mới đi tiếp vào bộ đọc câu như khi gõ.
/// Lớp trừu tượng để thay bằng bản giả khi kiểm thử.
abstract class VoiceInput {
  static VoiceInput instance = SystemVoiceInput();

  /// Xin quyền micro (lần đầu) và kiểm tra máy có dịch vụ nhận dạng giọng nói không.
  Future<bool> init();

  /// Bắt đầu nghe tiếng Việt. [onText] nhận câu tạm thời (final = false) và câu cuối (final = true);
  /// [onDone] gọi khi ngừng nghe (người dùng bấm dừng, im lặng quá lâu hoặc lỗi; [error] khác null khi lỗi).
  Future<void> start({required void Function(String text, bool isFinal) onText, required void Function(String? error) onDone});

  Future<void> stop();
}

class SystemVoiceInput implements VoiceInput {
  final SpeechToText _stt = SpeechToText();
  void Function(String? error)? _onDone;
  String? _localeId;

  @override
  Future<bool> init() async {
    final ok = await _stt.initialize(
      onError: (SpeechRecognitionError e) {
        final cb = _onDone;
        _onDone = null;
        cb?.call(e.errorMsg);
      },
      onStatus: (s) {
        if (s == SpeechToText.doneStatus || s == SpeechToText.notListeningStatus) {
          final cb = _onDone;
          _onDone = null;
          cb?.call(null);
        }
      },
      // Không xin thêm quyền Bluetooth: chỉ cần quyền micro.
      options: [SpeechToText.androidNoBluetooth],
    );
    if (ok && _localeId == null) {
      try {
        final vi = (await _stt.locales()).where((l) => l.localeId.toLowerCase().startsWith('vi'));
        _localeId = vi.isEmpty ? 'vi_VN' : vi.first.localeId;
      } catch (_) {
        _localeId = 'vi_VN';
      }
    }
    return ok;
  }

  @override
  Future<void> start({required void Function(String text, bool isFinal) onText, required void Function(String? error) onDone}) async {
    _onDone = onDone;
    await _stt.listen(
      onResult: (SpeechRecognitionResult r) => onText(r.recognizedWords, r.finalResult),
      listenOptions: SpeechListenOptions(
        localeId: _localeId,
        partialResults: true,
        listenMode: ListenMode.dictation,
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
        cancelOnError: true,
      ),
    );
  }

  @override
  Future<void> stop() => _stt.stop();
}

/// Lỗi của dịch vụ nhận giọng nói -> câu tiếng Việt dễ hiểu.
String voiceErrorMessage(String code) => switch (code) {
      'error_no_match' || 'error_speech_timeout' => 'Chưa nghe rõ, bạn thử nói lại gần micro hơn nhé.',
      'error_network' || 'error_network_timeout' || 'error_server_disconnected' => 'Nhận giọng nói cần mạng, kiểm tra kết nối rồi thử lại.',
      'error_permission' || 'error_insufficient_permissions' => 'Chưa có quyền dùng micro. Hãy bật quyền Micro cho SmartSpend trong Cài đặt của điện thoại.',
      'error_language_not_supported' || 'error_language_unavailable' => 'Máy chưa hỗ trợ nhận giọng nói tiếng Việt. Hãy cài gói ngôn ngữ Tiếng Việt cho dịch vụ giọng nói của máy.',
      'error_busy' => 'Dịch vụ giọng nói đang bận, thử lại sau giây lát.',
      _ => 'Không nhận được giọng nói ($code). Bạn có thể gõ thay thế.',
    };
