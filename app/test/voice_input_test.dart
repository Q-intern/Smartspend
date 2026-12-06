import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/core/voice_input.dart';
import 'package:smartspend/screens/ai_input_screen.dart';
import 'package:smartspend/state/app_data.dart';

/// Micro giả: kiểm thử phải điều khiển được câu nhận được và lỗi.
class _FakeVoice implements VoiceInput {
  bool available = true;
  bool listening = false;
  void Function(String, bool)? onText;
  void Function(String?)? onDone;

  @override
  Future<bool> init() async => available;

  @override
  Future<void> start({required void Function(String text, bool isFinal) onText, required void Function(String? error) onDone}) async {
    listening = true;
    this.onText = onText;
    this.onDone = onDone;
  }

  @override
  Future<void> stop() async {
    if (!listening) return;
    listening = false;
    onDone?.call(null);
  }

  void say(String t, {bool done = false}) {
    onText!(t, done);
    if (done) stop();
  }

  void fail(String code) {
    listening = false;
    onDone!(code);
  }
}

class _FakeParseApi extends ApiClient {
  _FakeParseApi(super.tokens);
  final sent = <String>[];
  @override
  Future<dynamic> post(String path, [Object? body]) async {
    // Không gọi expect ở đây: hàm này chạy giữa lúc pumpAndSettle (expect của flutter_test bị khóa lúc đó).
    if (path == '/ai/parse') sent.add((body as Map)['text'] as String);
    return {'engine': 'basic', 'items': [], 'remaining_today': 49};
  }
}

void main() {
  late _FakeVoice voice;
  late _FakeParseApi api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    voice = _FakeVoice();
    VoiceInput.instance = voice;
    api = _FakeParseApi(TokenStore());
  });

  Future<void> open(WidgetTester tester, {bool startVoice = false}) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppData>.value(value: AppData(api, SecureCache(Vault(iterations: 1000)))),
        Provider<ApiClient>.value(value: api),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.light), home: AiInputScreen(startVoice: startVoice)),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Mở từ nút micro: nghe ngay, hiện câu tạm, nói xong tự gửi phân tích', (tester) async {
    await open(tester, startVoice: true);
    expect(voice.listening, isTrue);
    expect(find.textContaining('Đang nghe'), findsOneWidget);
    voice.say('trưa nay ăn phở');
    await tester.pump();
    expect(find.text('trưa nay ăn phở'), findsOneWidget);
    expect(api.sent, isEmpty, reason: 'câu tạm thời chưa gửi');
    voice.say('trưa nay ăn phở năm mươi nghìn', done: true);
    await tester.pumpAndSettle();
    expect(api.sent, ['trưa nay ăn phở năm mươi nghìn']);
    expect(find.textContaining('Đang nghe'), findsNothing);
  });

  testWidgets('Bấm micro lần nữa thì dừng nghe, không tự gửi', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('voice_btn')));
    await tester.pumpAndSettle();
    expect(voice.listening, isTrue);
    voice.say('cà phê');
    await tester.tap(find.byKey(const ValueKey('voice_btn')));
    await tester.pumpAndSettle();
    expect(voice.listening, isFalse);
    expect(api.sent, isEmpty);
    expect(find.text('cà phê'), findsOneWidget, reason: 'giữ câu đã nghe để người dùng sửa rồi bấm Phân tích');
  });

  testWidgets('Lỗi nhận giọng nói và máy không có dịch vụ giọng nói: báo bằng tiếng Việt', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('voice_btn')));
    await tester.pumpAndSettle();
    voice.fail('error_no_match');
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa nghe rõ'), findsOneWidget);

    voice.available = false;
    await tester.tap(find.byKey(const ValueKey('voice_btn')));
    await tester.pumpAndSettle();
    expect(voice.listening, isFalse);
    expect(find.textContaining('chưa cấp quyền micro'), findsOneWidget);
  });
}
