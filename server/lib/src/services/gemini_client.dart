import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Gọi Gemini qua REST từ server. API key chỉ nằm ở server (biến môi trường).
/// Không bao giờ ghi nội dung gửi/nhận vào log.
///
/// Google có thể chặn theo vị trí máy chủ (lỗi 400 FAILED_PRECONDITION "User location is not supported",
/// gặp với Render đặt ở Singapore). Khi đó, nếu đã cấu hình Google Apps Script (GMAIL_SCRIPT_URL, GMAIL_SCRIPT_SECRET),
/// client chuyển sang gửi yêu cầu qua script (chạy trên hạ tầng của Google) và dùng đường này cho các lần sau.
class GeminiClient {
  final String apiKey;
  final String model;
  final String relayUrl;
  final String relaySecret;
  final String baseUrl;
  final http.Client _http;
  bool _viaRelay = false;

  GeminiClient(this.apiKey, this.model,
      {this.relayUrl = '', this.relaySecret = '', this.baseUrl = 'https://generativelanguage.googleapis.com', http.Client? client})
      : _http = client ?? http.Client();

  bool get enabled => apiKey.isNotEmpty;
  bool get _relayConfigured => relayUrl.isNotEmpty && relaySecret.isNotEmpty;

  /// Đang đi đường vòng qua Apps Script (để kiểm thử và ghi log).
  bool get viaRelay => _viaRelay;

  Future<(int, String)> _direct(Map<String, dynamic> body, Duration timeout) async {
    final uri = Uri.parse('$baseUrl/v1beta/models/$model:generateContent');
    final res = await _http
        .post(uri, headers: {'content-type': 'application/json', 'x-goog-api-key': apiKey}, body: jsonEncode(body))
        .timeout(timeout);
    return (res.statusCode, utf8.decode(res.bodyBytes));
  }

  /// Apps Script nhận yêu cầu, tự gọi Gemini rồi trả {ok, status, body}. Script trả 302 sang trang kết quả.
  Future<(int, String)> _relay(Map<String, dynamic> body, Duration timeout) async {
    var res = await _http
        .post(Uri.parse(relayUrl),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'secret': relaySecret, 'action': 'gemini', 'model': model, 'key': apiKey, 'body': body}))
        .timeout(timeout + const Duration(seconds: 10));
    final location = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && location != null) {
      res = await _http.get(Uri.parse(location)).timeout(const Duration(seconds: 15));
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    if (data is Map && data['ok'] == true && data['status'] is num && data['body'] is String) {
      return ((data['status'] as num).toInt(), data['body'] as String);
    }
    throw StateError('relay: ${data is Map ? data['error'] : 'phản hồi lạ'}');
  }

  static bool _locationBlocked(int status, String body) =>
      status == 400 && body.contains('FAILED_PRECONDITION') && body.contains('location');

  /// Trả về JSON đã giải mã, hoặc null nếu lỗi (server sẽ dùng bộ dự phòng).
  /// [jpegImage]: ảnh kèm theo (UC21), gửi dạng inline_data cùng yêu cầu, không lưu ở đâu cả.
  Future<Map<String, dynamic>?> generateJson({
    required String systemInstruction,
    required Object input,
    required Map<String, dynamic> schema,
    Duration timeout = const Duration(seconds: 20),
    List<int>? jpegImage,
  }) async {
    if (!enabled) return null;
    Map<String, dynamic> body(bool withSchema) => {
          'systemInstruction': {
            'parts': [
              {'text': systemInstruction}
            ]
          },
          'contents': [
            {
              'role': 'user',
              'parts': [
                if (jpegImage != null)
                  {
                    'inline_data': {'mime_type': 'image/jpeg', 'data': base64Encode(jpegImage)}
                  },
                {'text': jsonEncode(input)}
              ]
            }
          ],
          'generationConfig': {
            'responseMimeType': 'application/json',
            if (withSchema) 'responseSchema': schema,
          },
        };
    for (final withSchema in [true, false]) {
      try {
        var (status, text) = _viaRelay ? await _relay(body(withSchema), timeout) : await _direct(body(withSchema), timeout);
        if (!_viaRelay && _locationBlocked(status, text) && _relayConfigured) {
          stderr.writeln('[ai] Gemini chặn vị trí máy chủ, chuyển sang gọi qua Google Apps Script');
          _viaRelay = true;
          (status, text) = await _relay(body(withSchema), timeout);
        }
        if (status == 400 && withSchema && !_locationBlocked(status, text)) continue; // thử lại không kèm schema
        if (status != 200) {
          // Ghi kèm lý do Google trả về (vd "API key not valid") để dễ xử lý; không ghi nội dung gửi đi.
          var reason = '';
          try {
            final err = (jsonDecode(text) as Map)['error'] as Map?;
            reason = ' ${err?['status'] ?? ''}: ${err?['message'] ?? ''}';
          } catch (_) {}
          if (reason.length > 220) reason = reason.substring(0, 220);
          stderr.writeln('[ai] Gemini trả về mã $status$reason (model: $model${_viaRelay ? ', qua Apps Script' : ''})');
          return null;
        }
        final data = jsonDecode(text) as Map<String, dynamic>;
        final parts = (((data['candidates'] as List?)?.first as Map?)?['content'] as Map?)?['parts'] as List?;
        final out = parts?.map((p) => (p as Map)['text'] ?? '').join() ?? '';
        final cleaned = out.trim().replaceAll(RegExp(r'^```(json)?|```$'), '').trim();
        final v = jsonDecode(cleaned);
        return v is Map<String, dynamic> ? v : null;
      } catch (e) {
        stderr.writeln('[ai] lỗi gọi Gemini${_viaRelay ? ' qua Apps Script' : ''}: ${e is StateError ? e.message : e.runtimeType}');
        return null;
      }
    }
    return null;
  }
}
