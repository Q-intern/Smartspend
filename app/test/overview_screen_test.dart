import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/format.dart';
import 'package:smartspend/core/push.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/models/models.dart';
import 'package:smartspend/screens/overview_screen.dart';
import 'package:smartspend/state/app_data.dart';
import 'package:smartspend/state/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('vi'));

  AppData buildSampleData(ApiClient api) {
    final vault = Vault();
    final data = AppData(api, SecureCache(vault));
    data.me = {'id': 'u1', 'full_name': 'Nguyễn Văn Quý', 'email': 'quy@example.com'};
    data.wallets = [
      const Wallet(id: 'w_cash', name: 'Tiền mặt', type: 'cash', balance: 1500000),
    ];
    data.overview = {
      'month': {'income': 0, 'expense': 0, 'net': 0, 'change_percent': <String, dynamic>{}},
      'main_budget': {
        'id': 'b1',
        'name': 'Chi tiêu tháng',
        'amount_limit': 5000000,
        'period': 'month',
        'scope': 'all',
        'spent': 300000,
        'remaining': 4700000,
        'percent': 6.0,
        'days_left': 15,
        'daily_allowance': 313333,
        'status': 'green',
        'category_ids': <String>[],
        'categories': <Map<String, dynamic>>[],
      },
      'unread_alerts': 0,
    };
    data.overviewMonthTxs = [
      Tx(
        id: 'tx_today',
        type: 'expense',
        amount: 50000,
        occurredAt: DateTime(2026, 11, 30, 8, 30),
        note: 'Ăn sáng',
        walletId: 'w_cash',
        walletName: 'Tiền mặt',
        walletType: 'cash',
        categoryId: 'c1',
        categoryName: 'Ăn uống',
        categoryIcon: 'food',
        categoryColor: '#D9822B',
      ),
      Tx(
        id: 'tx_earlier',
        type: 'income',
        amount: 2000000,
        occurredAt: DateTime(2026, 11, 5, 9, 0),
        note: 'Thưởng',
        walletId: 'w_cash',
        walletName: 'Tiền mặt',
        walletType: 'cash',
        categoryId: 'c2',
        categoryName: 'Thưởng',
      ),
    ];
    data.overviewRecentPool = List.of(data.overviewMonthTxs);
    return data;
  }

  testWidgets('Màn Tổng quan: lời chào theo giờ + tên ngắn, 3 chip lọc ví, Ngày|Tháng, Chênh lệch, gợi ý thêm ví & ẩn số tiền',
      (tester) async {
    tester.view.physicalSize = const Size(412, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tokens = TokenStore();
    final api = ApiClient(tokens);
    final vault = Vault();
    final cache = SecureCache(vault);
    final push = PushService(api);
    final session = Session(tokens: tokens, api: api, vault: vault, cache: cache, push: push);
    final data = buildSampleData(api);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<Session>.value(value: session),
          ChangeNotifierProvider<AppData>.value(value: data),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: OverviewScreen(
            onOpenTab: (_) {},
            nowOverride: DateTime(2026, 11, 30, 8, 15), // 08:15 -> Chào buổi sáng + mặt trời
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Header: lời chào buổi sáng, chỉ hiện tên ngắn "Quý", icon mặt trời
    expect(find.text('Chào buổi sáng, Quý'), findsOneWidget);
    expect(find.byIcon(Icons.wb_sunny_rounded), findsOneWidget);

    // 2. Mặc định chọn "Tất cả" + "Tháng"
    expect(find.bySemanticsLabel('Lọc theo ví: Tất cả, đang chọn'), findsOneWidget);
    expect(find.bySemanticsLabel('Lọc theo ví: Tiền mặt, chưa chọn'), findsOneWidget);
    expect(find.bySemanticsLabel('Lọc theo ví: Ngân hàng, chưa chọn'), findsOneWidget);
    expect(find.text('Tổng số dư'), findsOneWidget);
    expect(find.text('1.500.000đ'), findsOneWidget);
    expect(find.text('Thu tháng này'), findsOneWidget);
    expect(find.text('Chi tháng này'), findsOneWidget);
    expect(find.text('Chênh lệch: '), findsOneWidget);
    expect(find.text('+1.950.000đ'), findsOneWidget, reason: 'Chênh lệch = 2.000.000 - 50.000');
    // Ô ngân sách chính và tin tóm tắt của trợ lý (số liệu lấy từ ngân sách do server tính)
    expect(find.text('Chi tiêu tháng'), findsOneWidget);
    expect(find.text('6%'), findsOneWidget);
    expect(
      find.text('Hôm nay bạn đã chi 50.000đ. Ngân sách "Chi tiêu tháng" còn 4.700.000đ cho 15 ngày, khoảng 313.333đ mỗi ngày.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('asst_input')), findsOneWidget);

    // 3. Chuyển sang kỳ "Ngày": Tổng số dư giữ nguyên 1.500.000đ, Thu/Chi/Chênh lệch đổi theo hôm nay
    await tester.tap(find.text('Ngày'));
    await tester.pumpAndSettle();
    expect(find.text('1.500.000đ'), findsOneWidget, reason: 'Tổng số dư không đổi khi đổi sang Ngày');
    expect(find.text('Thu hôm nay'), findsOneWidget);
    expect(find.text('Chi hôm nay'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('net_all_day_-50000_false')),
        matching: find.text('-50.000đ'),
      ),
      findsOneWidget,
      reason: 'Chênh lệch hôm nay = 0 - 50.000',
    );

    // 4. Chọn chip "Ngân hàng" (chưa có ví ngân hàng): cuộn ngang nếu phông chữ lớn rồi chạm chọn
    await tester.ensureVisible(find.text('Ngân hàng'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ngân hàng'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Lọc theo ví: Ngân hàng, đang chọn'), findsOneWidget);
    expect(find.text('Số dư ngân hàng'), findsOneWidget);
    expect(find.text('Chưa có ví ngân hàng · Thêm ví'), findsOneWidget);

    // 5. Bật chế độ ẩn số tiền: mọi số tiền đều hiện ••••••
    await tester.tap(find.byTooltip('Ẩn số tiền'));
    await tester.pumpAndSettle();
    expect(find.text(hiddenMoney), findsWidgets);
    expect(find.text('1.500.000đ'), findsNothing);
  });
}
