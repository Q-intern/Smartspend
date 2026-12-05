import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/ai_chat_screen.dart';
import 'package:smartspend/state/app_data.dart';

/// API giả cho màn "Hỏi AI về chi tiêu".
class _FakeChatApi extends ApiClient {
  _FakeChatApi(super.tokens);
  final asked = <String>[];
  final contexts = <Object?>[];
  var remaining = 30;

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    expect(path, '/ai/chat');
    final q = (body as Map)['question'] as String;
    asked.add(q);
    contexts.add((body)['context']);
    if (q.contains('hết lượt')) {
      throw ApiException(429, 'ai_limit', 'Bạn đã dùng hết lượt hỏi đáp hôm nay, vui lòng thử lại vào ngày mai.');
    }
    remaining--;
    return {
      'intent': 'spend_total',
      'answer': 'Tháng này (12/2026), bạn đã chi 1.250.000đ (8 khoản).',
      'context': {'intent': 'spend_total', 'period': 'this_month', 'category_id': 'c1'},
      'engine': 'gemini',
      'remaining_today': remaining,
    };
  }
}

void main() {
  late _FakeChatApi api;
  late AppData data;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    api = _FakeChatApi(TokenStore());
    data = AppData(api, SecureCache(Vault(iterations: 1000)));
  });

  Future<void> open(WidgetTester tester) => tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AppData>.value(value: data),
          Provider<ApiClient>.value(value: api),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const AiChatScreen()),
      ));

  testWidgets('Bấm câu hỏi mẫu: gửi lên server, hiện câu trả lời và số lượt còn lại', (tester) async {
    await open(tester);
    expect(find.text('Gợi ý câu hỏi'), findsOneWidget);
    await tester.tap(find.text('Tháng này tôi chi bao nhiêu?'));
    await tester.pumpAndSettle();
    expect(api.asked, ['Tháng này tôi chi bao nhiêu?']);
    expect(find.textContaining('1.250.000đ'), findsOneWidget);
    expect(find.text('Còn 29 câu hỏi hôm nay'), findsOneWidget);
    expect(find.textContaining('Hiểu câu hỏi bằng Gemini'), findsOneWidget);
    expect(find.text('Gợi ý câu hỏi'), findsNothing);
  });

  testWidgets('Câu sau gửi kèm ngữ cảnh của câu trước; "Cuộc trò chuyện mới" xóa ngữ cảnh', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tháng này tôi chi bao nhiêu?'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'còn tháng trước thì sao?');
    await tester.tap(find.byTooltip('Gửi'));
    await tester.pumpAndSettle();
    expect(api.contexts, [null, {'intent': 'spend_total', 'period': 'this_month', 'category_id': 'c1'}]);
    await tester.tap(find.byTooltip('Cuộc trò chuyện mới'));
    await tester.pumpAndSettle();
    expect(find.text('Gợi ý câu hỏi'), findsOneWidget);
    await tester.ensureVisible(find.text('Số dư các ví'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Số dư các ví'));
    await tester.pumpAndSettle();
    expect(api.contexts.last, isNull);
  });

  testWidgets('Gõ câu hỏi rồi gửi; hết lượt thì hiện thông báo của server', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'tôi hết lượt chưa');
    await tester.tap(find.byTooltip('Gửi'));
    await tester.pumpAndSettle();
    expect(find.textContaining('hết lượt hỏi đáp'), findsOneWidget);
  });

  testWidgets('Đang ẩn số tiền thì che số tiền trong câu trả lời', (tester) async {
    data.hideAmounts = true;
    await open(tester);
    await tester.ensureVisible(find.text('Số dư các ví'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Số dư các ví'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1.250.000đ'), findsNothing);
    expect(find.textContaining('Số tiền đang được ẩn'), findsOneWidget);
  });
}
