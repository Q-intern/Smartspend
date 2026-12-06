import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/push.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/shell.dart';
import 'package:smartspend/screens/wallet_screens.dart';
import 'package:smartspend/state/app_data.dart';
import 'package:smartspend/state/session.dart';

class _FakeShellApi extends ApiClient {
  final List<Map<String, dynamic>> walletJson;
  _FakeShellApi({required this.walletJson}) : super(TokenStore());

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    return switch (path) {
      '/me' => {'id': 'u1', 'full_name': 'Nguyễn Quý', 'email': 'quy@vidu.vn', 'features': <String, dynamic>{}},
      '/wallets' => {'items': walletJson, 'total_balance': 1000000, 'total_approx': false, 'rates': {'USD': 2500000}},
      '/categories' => {'items': []},
      '/reports/overview' => {
          'month': {'income': 0, 'expense': 0, 'net': 0, 'change_percent': <String, dynamic>{}},
          'main_budget': null,
          'recent_transactions': [],
          'recent_pool': [],
          'month_transactions': [],
          'unread_alerts': 0,
        },
      '/budgets' => {'items': []},
      '/settings' => {'budget_alerts_enabled': true, 'smart_alerts_enabled': true},
      '/transactions' => {'items': [], 'next_cursor': null, 'totals': {'income': 0, 'expense': 0, 'count': 0}},
      '/ai/insights' => {'items': [], 'manual_remaining_today': 3, 'engine': 'basic'},
      '/ai/forecast' => {'enough_data': false, 'message': 'Chưa đủ dữ liệu'},
      _ => <String, dynamic>{},
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('vi'));

  testWidgets('HomeShell: 5 tab, ẩn FAB ở tab Ví, giữ bộ lọc khi đổi tab và ẩn/hiện khi cuộn', (tester) async {
    tester.view.physicalSize = const Size(412, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = _FakeShellApi(walletJson: [
      {
        'id': 'w1',
        'name': 'Tiền mặt',
        'type': 'cash',
        'balance': 1000000,
        'currency': 'VND',
        'note': 'Chi tiêu hằng ngày',
        'include_in_total': true,
        'is_archived': false,
        'tx_count': 1,
      },
      {
        'id': 'w2',
        'name': 'Quỹ USD',
        'type': 'bank',
        'balance': 25050,
        'currency': 'USD',
        'note': 'Để dành du lịch',
        'include_in_total': false,
        'is_archived': false,
        'tx_count': 0,
      },
    ]);
    final tokens = TokenStore();
    final vault = Vault();
    final cache = SecureCache(vault);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: cache, push: PushService(api));
    session.status = SessionStatus.ready;
    final data = AppData(api, cache);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<Session>.value(value: session),
          ChangeNotifierProvider<AppData>.value(value: data),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const HomeShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Có đủ 5 tab; tab Trợ lý có ô nhập riêng nên không có FAB
    for (final label in ['Trợ lý', 'Giao dịch', 'Ví', 'Ngân sách', 'Báo cáo']) {
      expect(find.descendant(of: find.byKey(const ValueKey('shell_bottom_nav')), matching: find.text(label)), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('shell_add_tx_fab')), findsNothing);
    expect(find.byKey(const ValueKey('asst_input')), findsOneWidget);

    // Chọn bộ lọc "Ngày" ở Tổng quan
    await tester.tap(find.text('Ngày'));
    await tester.pumpAndSettle();
    expect(find.text('Thu hôm nay'), findsOneWidget);

    // 2. Tab Trợ lý có ô nhập cố định: cuộn xuống không ẩn thanh điều hướng
    await tester.drag(find.byType(ListView).first, const Offset(0, -180));
    await tester.pumpAndSettle();
    final navIgnore = tester.widget<IgnorePointer>(
      find.ancestor(of: find.byKey(const ValueKey('shell_bottom_nav')), matching: find.byType(IgnorePointer)).first,
    );
    expect(navIgnore.ignoring, false, reason: 'Tab Trợ lý luôn hiện thanh điều hướng');
    await tester.drag(find.byType(ListView).first, const Offset(0, 180));
    await tester.pumpAndSettle();

    // 3. Chuyển sang tab Ví (index 2): ẩn FAB, hiện ghi chú ví, tiền tệ USD, nhãn "Không tính vào tổng", thẻ "+ Thêm ví"
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('shell_bottom_nav')), matching: find.text('Ví')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shell_add_tx_fab')), findsNothing, reason: 'Tab Ví không hiện FAB thêm giao dịch');
    expect(find.text('Chi tiêu hằng ngày'), findsOneWidget);
    expect(find.text('Để dành du lịch'), findsOneWidget);
    expect(find.text('Không tính vào tổng'), findsOneWidget);
    expect(find.text(r'250,50 $'), findsOneWidget);
    expect(find.text('+ Thêm ví'), findsOneWidget);

    // 4. Tab Giao dịch có FAB thêm giao dịch
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('shell_bottom_nav')), matching: find.text('Giao dịch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shell_add_tx_fab')), findsOneWidget);

    // 5. Quay lại tab Trợ lý: bộ lọc "Ngày" vẫn được giữ nguyên
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('shell_bottom_nav')), matching: find.text('Trợ lý')));
    await tester.pumpAndSettle();
    expect(find.text('Thu hôm nay'), findsOneWidget, reason: 'Giữ lựa chọn bộ lọc khi đổi tab');
  });

  testWidgets('Tab Ví: trạng thái rỗng và cảnh báo khi chưa đủ 2 ví để chuyển tiền', (tester) async {
    final api = _FakeShellApi(walletJson: []);
    final data = AppData(api, SecureCache(Vault()));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AppData>.value(value: data),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const WalletsScreen(standalone: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Chưa có ví nào'), findsOneWidget);
    expect(find.text('Thêm ví đầu tiên'), findsOneWidget);

    await tester.tap(find.byTooltip('Chuyển tiền'));
    await tester.pumpAndSettle();
    expect(find.text('Cần ít nhất 2 ví để chuyển tiền'), findsOneWidget);
    expect(find.text('Thêm ví'), findsOneWidget);
  });
}
