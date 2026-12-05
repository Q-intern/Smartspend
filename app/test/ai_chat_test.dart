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
  var remaining = 30;

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    expect(path, '/ai/chat');
    final q = (body as Map)['question'] as String;
    asked.add(q);
    if (q.contains('hết lượt')) {
      throw ApiException(429, 'ai_limit', 'Bạn đã dùng hết lượt hỏi đáp hôm nay, vui lòng thử lại vào ngày mai.');
    }
    remaining--;
    return {'intent': 'spend_total', 'answer': 'Tháng này (12/2026), bạn đã chi 1.250.000đ (8 khoản).', 'remaining_today': remaining};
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
    expect(find.text('Gợi ý câu hỏi'), findsNothing);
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
    await tester.tap(find.text('Số dư các ví'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1.250.000đ'), findsNothing);
    expect(find.textContaining('Số tiền đang được ẩn'), findsOneWidget);
  });
}
