import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/models/models.dart';
import 'package:smartspend/screens/assistant.dart';
import 'package:smartspend/state/app_data.dart';

/// Màn chính kiểu trợ lý: một ô nhập vừa ghi chi tiêu vừa hỏi; bản nháp lưu ngay trong khung.
class _Api extends ApiClient {
  _Api() : super(TokenStore());
  final posts = <String>[];
  List<Map<String, dynamic>> insights = [];
  bool noCategory = false;

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => switch (path) {
        '/ai/insights' => {'items': insights, 'manual_remaining_today': 3, 'engine': 'basic'},
        _ => <String, dynamic>{},
      };

  @override
  Future<dynamic> patch(String path, Object body) async => null;

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    posts.add(path);
    final b = (body as Map?) ?? {};
    return switch (path) {
      '/ai/parse' => {
          'engine': 'basic',
          'items': [
            {'type': 'expense', 'amount': 45000, 'category_id': noCategory ? null : 'c1', 'wallet_id': null, 'note': 'Phở', 'occurred_at': '2026-12-06T05:00:00Z', 'missing': ['wallet_id']}
          ],
          'remaining_today': 49
        },
      '/ai/chat' => {'engine': 'gemini', 'answer': 'Tháng này bạn đã chi 150.000đ (3 khoản).', 'context': {'intent': 'spend_total'}, 'remaining_today': 29},
      '/transactions' => {
          'id': 't9', 'type': 'expense', 'amount': b['amount'], 'occurred_at': b['occurred_at'], 'wallet_id': 'w1',
          'wallet_name': 'Tiền mặt', 'category_id': 'c1', 'category_name': 'Ăn uống', 'source': 'ai'
        },
      _ => <String, dynamic>{},
    };
  }
}

void main() {
  late _Api api;
  late AppData data;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    api = _Api();
    data = AppData(api, SecureCache(Vault(iterations: 1000)))
      ..wallets = [const Wallet(id: 'w1', name: 'Tiền mặt', type: 'cash', balance: 500000)]
      ..categories = [TxCategory.fromJson({'id': 'c1', 'name': 'Ăn uống', 'type': 'expense'})]
      ..settings = {'ai_third_party_enabled': true}
      ..overview = {'main_budget': null};
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppData>.value(value: data),
        Provider<ApiClient>.value(value: api),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(body: AssistantPanel(header: const [Text('đầu trang')], onRefresh: () async {})),
      ),
    ));
    await tester.pumpAndSettle();
  }

  test('Phân biệt câu hỏi với câu ghi chi tiêu', () {
    for (final q in ['Tháng này tôi chi bao nhiêu?', 'tôi tiêu nhiều nhất vào đâu', 'so với tháng trước thế nào', 'số dư các ví', 'liệt kê giao dịch hôm nay']) {
      expect(looksLikeQuestion(q), isTrue, reason: q);
    }
    for (final s in ['trưa nay ăn phở 45k', 'cà phê 25k, gửi xe 5k', 'nhận lương 15tr', 'đổ xăng 80 nghìn']) {
      expect(looksLikeQuestion(s), isFalse, reason: s);
    }
  });

  testWidgets('Tin tóm tắt khi chưa có ngân sách, gợi ý AI hiện thành tin của trợ lý', (tester) async {
    api.insights = [
      {'id': 'i1', 'kind': 'habit', 'title': 'Cà phê tăng 30%', 'content': 'Tuần này bạn uống cà phê nhiều hơn.', 'status': 'new', 'created_at': '2026-12-06T00:00:00Z'}
    ];
    await open(tester);
    expect(find.textContaining('Hôm nay bạn chưa ghi khoản chi nào'), findsOneWidget);
    expect(find.textContaining('Đặt một ngân sách'), findsOneWidget);
    expect(find.text('Cà phê tăng 30%'), findsOneWidget);
  });

  testWidgets('Câu ghi chi tiêu không nói ví: chọn sẵn ví VND đầu tiên (bỏ qua ví ngoại tệ), bấm Lưu là lưu giao dịch', (tester) async {
    data.wallets = [
      const Wallet(id: 'w0', name: 'Ví Đô', type: 'bank', currency: 'USD'),
      const Wallet(id: 'w1', name: 'Tiền mặt', type: 'cash', balance: 500000),
    ];
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('asst_input')), 'trưa nay ăn phở 45k');
    await tester.pump();
    expect(find.byTooltip('Gửi'), findsOneWidget, reason: 'có chữ thì nút micro đổi thành nút gửi');
    await tester.tap(find.byKey(const ValueKey('asst_send')));
    await tester.pumpAndSettle();
    expect(api.posts, ['/ai/parse']);
    expect(find.byKey(const ValueKey('asst_draft')), findsOneWidget);
    expect(find.text('Phở · Ăn uống · Tiền mặt'), findsOneWidget);
    expect(find.text('-45.000đ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('asst_draft_save')));
    await tester.pumpAndSettle();
    expect(api.posts, contains('/transactions'));
    expect(find.textContaining('Đã lưu'), findsOneWidget);
  });

  testWidgets('Câu hỏi: gửi thẳng cho Hỏi AI, hiện câu trả lời và nguồn hiểu câu', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tháng này tôi chi bao nhiêu?'));
    await tester.pumpAndSettle();
    expect(api.posts, ['/ai/chat']);
    expect(find.text('Tháng này bạn đã chi 150.000đ (3 khoản).'), findsOneWidget);
    expect(find.textContaining('Hiểu câu bằng Gemini'), findsOneWidget);
  });

  testWidgets('Thiếu danh mục: nút Bổ sung mở màn sửa; thoát ra không lưu thì thẻ vẫn còn nút, không báo đã lưu', (tester) async {
    api.noCategory = true;
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('asst_input')), 'mua nước 12k');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('asst_send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Còn thiếu danh mục'), findsOneWidget);
    expect(find.text('Bổ sung'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('asst_draft_save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Xem trước'), findsOneWidget, reason: 'mở màn sửa');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Bổ sung'), findsOneWidget, reason: 'chưa lưu thì thẻ vẫn chờ bổ sung');
    expect(find.textContaining('Đã lưu'), findsNothing);
    expect(api.posts.where((p) => p == '/transactions'), isEmpty);
  });

  testWidgets('Bấm Sửa rồi lưu ở màn xem trước: thẻ chuyển thành Đã lưu', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('asst_input')), 'trưa nay ăn phở 45k');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('asst_send')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('asst_draft_edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xác nhận lưu'));
    await tester.pumpAndSettle();
    expect(api.posts.where((p) => p == '/transactions').length, 1);
    expect(find.byKey(const ValueKey('asst_draft_save')), findsNothing);
    expect(find.textContaining('Đã lưu'), findsWidgets);
  });
}
