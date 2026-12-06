import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/tx_form_screen.dart';
import 'package:smartspend/screens/wallet_screens.dart';
import 'package:smartspend/state/app_data.dart';

class _InMemoryTransferApi extends ApiClient {
  _InMemoryTransferApi() : super(TokenStore());

  final List<Map<String, dynamic>> wallets = [
    {
      'id': 'w_vnd',
      'name': 'Tiền mặt',
      'type': 'cash',
      'balance': 500000,
      'currency': 'VND',
      'note': '',
      'include_in_total': true,
      'is_archived': false,
      'tx_count': 1,
      'has_any_tx': true,
    },
    {
      'id': 'w_usd',
      'name': 'Thẻ USD',
      'type': 'bank',
      'balance': 1000, // $10.00
      'currency': 'USD',
      'note': 'Tài khoản ngoại tệ',
      'include_in_total': true,
      'is_archived': false,
      'tx_count': 0,
      'has_any_tx': true,
      'exchange_rate_hundredths': 2500000,
    },
  ];
  final Map<String, int> rates = {'USD': 2500000}; // 1 USD = 25.000₫
  final List<Map<String, dynamic>> txs = [];
  Map<String, dynamic>? lastWalletCreated;

  Map<String, dynamic> _wById(String id) => wallets.firstWhere((w) => w['id'] == id);

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    return switch (path) {
      '/wallets' => {
          'items': wallets,
          'total_balance': 500000 + 250000,
          'total_approx': true,
          'rates': rates,
        },
      '/reports/overview' => {
          'month': {'income': 0, 'expense': 0, 'net': 0, 'change_percent': <String, dynamic>{}},
          'main_budget': null,
          'recent_transactions': txs,
          'recent_pool': txs,
          'month_transactions': txs,
          'unread_alerts': 0,
        },
      '/budgets' => {'items': []},
      _ => <String, dynamic>{},
    };
  }

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    final map = Map<String, dynamic>.from(body as Map);
    if (path == '/wallets') {
      lastWalletCreated = map;
      final w = {
        'id': 'w_new',
        'name': map['name'],
        'type': map['type'],
        'balance': map['initial_balance'] ?? 0,
        'currency': map['currency'] ?? 'VND',
        'note': map['note'] ?? '',
        'include_in_total': map['include_in_total'] ?? true,
        'is_archived': false,
        'tx_count': 0,
        'has_any_tx': false,
      };
      if (map['exchange_rate_hundredths'] != null) {
        rates[w['currency'] as String] = map['exchange_rate_hundredths'] as int;
      }
      wallets.add(w);
      return w;
    }
    if (path == '/transfers') {
      final fw = _wById(map['from_wallet_id'] as String);
      final tw = _wById(map['to_wallet_id'] as String);
      final amt = map['amount'] as int;
      final toAmt = (map['to_amount'] as int?) ?? amt;
      fw['balance'] = (fw['balance'] as int) - amt;
      tw['balance'] = (tw['balance'] as int) + toAmt;
      final row = {
        'id': 'tr_1',
        'type': 'transfer',
        'source': 'manual',
        'amount': amt,
        'to_amount': toAmt,
        'occurred_at': map['occurred_at'],
        'note': map['note'],
        'wallet_id': fw['id'],
        'wallet_name': fw['name'],
        'wallet_type': fw['type'],
        'wallet_currency': fw['currency'],
        'to_wallet_id': tw['id'],
        'to_wallet_name': tw['name'],
        'to_wallet_type': tw['type'],
        'to_wallet_currency': tw['currency'],
        'warnings': <String>[],
      };
      txs.add(row);
      return row;
    }
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> patch(String path, [Object? body]) async {
    final map = Map<String, dynamic>.from(body as Map);
    if (path.startsWith('/transfers/')) {
      final id = path.split('/').last;
      final old = txs.firstWhere((t) => t['id'] == id);
      final oldFw = _wById(old['wallet_id'] as String);
      final oldTw = _wById(old['to_wallet_id'] as String);
      oldFw['balance'] = (oldFw['balance'] as int) + (old['amount'] as int);
      oldTw['balance'] = (oldTw['balance'] as int) - (old['to_amount'] as int);

      final fw = _wById(map['from_wallet_id'] as String);
      final tw = _wById(map['to_wallet_id'] as String);
      final amt = map['amount'] as int;
      final toAmt = (map['to_amount'] as int?) ?? amt;
      fw['balance'] = (fw['balance'] as int) - amt;
      tw['balance'] = (tw['balance'] as int) + toAmt;
      old
        ..['amount'] = amt
        ..['to_amount'] = toAmt
        ..['wallet_id'] = fw['id']
        ..['wallet_name'] = fw['name']
        ..['wallet_type'] = fw['type']
        ..['wallet_currency'] = fw['currency']
        ..['to_wallet_id'] = tw['id']
        ..['to_wallet_name'] = tw['name']
        ..['to_wallet_type'] = tw['type']
        ..['to_wallet_currency'] = tw['currency']
        ..['note'] = map['note'];
      return old;
    }
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> delete(String path, {Object? body, Map<String, dynamic>? query}) async {
    if (path.startsWith('/transfers/')) {
      final id = path.split('/').last;
      final old = txs.firstWhere((t) => t['id'] == id);
      final fw = _wById(old['wallet_id'] as String);
      final tw = _wById(old['to_wallet_id'] as String);
      fw['balance'] = (fw['balance'] as int) + (old['amount'] as int);
      tw['balance'] = (tw['balance'] as int) - (old['to_amount'] as int);
      txs.removeWhere((t) => t['id'] == id);
      return {'id': id, 'deleted': true};
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('vi'));

  testWidgets('Form ví: chọn ngoại tệ mở ô tỷ giá, cắt khoảng trắng ghi chú, và khóa tiền tệ khi ví đã có giao dịch',
      (tester) async {
    tester.view.physicalSize = const Size(412, 950);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = _InMemoryTransferApi();
    final data = AppData(api, SecureCache(Vault()));
    await data.reloadWallets();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AppData>.value(value: data),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => openWalletForm(ctx),
                    child: const Text('Mở thêm ví'),
                  ),
                  ElevatedButton(
                    onPressed: () => openWalletForm(ctx, edit: data.wallets.first),
                    child: const Text('Mở sửa ví cũ'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 1. Tạo ví ngoại tệ EUR
    await tester.tap(find.text('Mở thêm ví'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallet_exchange_rate_field')), findsNothing, reason: 'Mặc định VND không hiện ô tỷ giá');

    await tester.tap(find.byKey(const ValueKey('wallet_currency_picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'EUR');
    await tester.pumpAndSettle();
    await tester.tap(find.text('EUR - Euro (€)'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('wallet_exchange_rate_field')), findsOneWidget, reason: 'Chọn ngoại tệ thì hiện ô tỷ giá');
    await tester.enterText(find.widgetWithText(TextField, 'Tên ví'), '  Ví Du Lịch Châu Âu  ');
    await tester.enterText(find.byKey(const ValueKey('wallet_exchange_rate_field')), '27500');
    await tester.enterText(find.byKey(const ValueKey('wallet_note_field')), '  Quỹ đi Pháp  ');
    await tester.tap(find.byKey(const ValueKey('wallet_include_in_total_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();

    expect(api.lastWalletCreated, isNotNull);
    expect(api.lastWalletCreated!['name'], 'Ví Du Lịch Châu Âu');
    expect(api.lastWalletCreated!['currency'], 'EUR');
    expect(api.lastWalletCreated!['exchange_rate_hundredths'], 2750000);
    expect(api.lastWalletCreated!['note'], 'Quỹ đi Pháp');
    expect(api.lastWalletCreated!['include_in_total'], false);

    // 2. Mở sửa ví đã có giao dịch -> khóa ô đơn vị tiền tệ kèm giải thích
    await tester.tap(find.text('Mở sửa ví cũ'));
    await tester.pumpAndSettle();
    expect(find.text('Không thể đổi đơn vị tiền tệ khi ví đã có giao dịch hoặc số dư khác 0'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);
  });

  testWidgets('Chuyển tiền giữa các ví: tự điền số tiền nhận ngoại tệ, cảnh báo âm ví nguồn, sửa & xóa đồng bộ 2 đầu',
      (tester) async {
    tester.view.physicalSize = const Size(412, 950);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = _InMemoryTransferApi();
    final data = AppData(api, SecureCache(Vault()));
    await data.reloadWallets();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AppData>.value(value: data),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Column(
                children: [
                  ElevatedButton(
                    onPressed: () => Navigator.push(
                      ctx,
                      MaterialPageRoute(builder: (_) => const TxFormScreen(initialMode: 'transfer')),
                    ),
                    child: const Text('Mở chuyển tiền'),
                  ),
                  ElevatedButton(
                    onPressed: () => Navigator.push(
                      ctx,
                      MaterialPageRoute(builder: (_) => TxFormScreen(edit: data.overviewRecentPool.first)),
                    ),
                    child: const Text('Sửa chuyển tiền'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 1. Tạo chuyển tiền từ Tiền mặt (500.000đ) sang Thẻ USD ($10.00) với số tiền 600.000đ (> số dư -> cảnh báo âm)
    await tester.tap(find.text('Mở chuyển tiền'));
    await tester.pumpAndSettle();

    // Ô số tiền mặc định mở bàn phím số lớn; chuyển sang bàn phím của máy để gõ.
    await tester.tap(find.byKey(const ValueKey('transfer_amount_keyboard')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('transfer_amount_field')), '600000');
    await tester.pumpAndSettle();

    // Tỷ giá 1 USD = 25.000₫ -> 600.000₫ tự điền 24 USD; người dùng sửa lại thành 23,50 USD do phí
    final toField = tester.widget<TextField>(find.byKey(const ValueKey('transfer_to_amount_field')));
    expect(toField.controller!.text, '24');
    await tester.enterText(find.byKey(const ValueKey('transfer_to_amount_field')), '23,50');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Chuyển tiền'));
    // BusyButton đang quay vòng chờ hộp thoại xác nhận đóng nên dùng pump() thay vì pumpAndSettle().
    await tester.pump(const Duration(milliseconds: 300));

    // Hiện hộp thoại cảnh báo "Số dư ví nguồn sẽ âm"
    expect(find.text('Số dư ví nguồn sẽ âm'), findsOneWidget);
    await tester.tap(find.text('Xác nhận chuyển'));
    await tester.pumpAndSettle();

    // Kiểm tra số dư cả 2 ví: Tiền mặt 500k - 600k = -100k; Thẻ USD 1000 + 2350 = 3350 ($33.50)
    expect(data.walletById('w_vnd')!.balance, -100000);
    expect(data.walletById('w_usd')!.balance, 3350);
    expect(data.computeOverview(DateTime(2026, 11, 30, 12)).income, 0, reason: 'Không lọt vào Thu');
    expect(data.computeOverview(DateTime(2026, 11, 30, 12)).expense, 0, reason: 'Không lọt vào Chi');

    // 2. Mở sửa giao dịch chuyển tiền rồi xóa -> hoàn lại đúng số dư ban đầu cả 2 ví
    await tester.tap(find.text('Sửa chuyển tiền'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Xóa chuyển tiền'));
    await tester.pumpAndSettle();
    expect(find.text('Xóa giao dịch chuyển tiền?'), findsOneWidget);
    await tester.tap(find.text('Xóa'));
    await tester.pumpAndSettle();

    expect(data.walletById('w_vnd')!.balance, 500000);
    expect(data.walletById('w_usd')!.balance, 1000);
  });
}
