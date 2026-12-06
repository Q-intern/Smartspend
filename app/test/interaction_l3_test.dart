import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
import 'package:smartspend/state/app_data.dart';
import 'package:smartspend/state/session.dart';
import 'package:smartspend/widgets/amount_pad.dart';

/// Giao diện mức 3: bàn phím số lớn có cộng trừ, vuốt để sửa/xóa giao dịch.
final _now = DateTime.now();
Map<String, dynamic> _tx(String id, int amt, String note, int minAgo) => {
      'id': id, 'type': 'expense', 'source': 'manual', 'amount': amt,
      'occurred_at': _now.subtract(Duration(minutes: minAgo)).toUtc().toIso8601String(), 'note': note,
      'wallet_id': 'w1', 'wallet_name': 'Tiền mặt', 'wallet_type': 'cash', 'wallet_currency': 'VND',
      'category_id': 'c1', 'category_name': 'Ăn uống', 'category_icon': 'food', 'category_color': '#E67E22',
    };

class _Api extends ApiClient {
  _Api() : super(TokenStore());
  final deleted = <String>[];
  final items = [_tx('t1', 45000, 'Phở bò', 1), _tx('t2', 25000, 'Cà phê sữa', 2)];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => switch (path) {
        '/me' => {'id': 'u1', 'full_name': 'Người Thử', 'email': 'a@b.vn', 'features': <String, dynamic>{}},
        '/wallets' => {
            'items': [
              {'id': 'w1', 'name': 'Tiền mặt', 'type': 'cash', 'balance': 1000000, 'currency': 'VND', 'include_in_total': true, 'is_archived': false, 'tx_count': 2}
            ],
            'total_balance': 1000000, 'total_approx': false, 'rates': {}
          },
        '/categories' => {'items': []},
        '/reports/overview' => {
            'month': {'income': 0, 'expense': 0, 'net': 0, 'change_percent': <String, dynamic>{}},
            'main_budget': null, 'recent_transactions': [], 'recent_pool': [], 'month_transactions': [], 'unread_alerts': 0,
          },
        '/budgets' => {'items': []},
        '/settings' => {'budget_alerts_enabled': true, 'smart_alerts_enabled': true},
        '/transactions' => {
            'items': items.where((t) => !deleted.contains(t['id'])).toList(),
            'next_cursor': null,
            'totals': {'income': 0, 'expense': 0, 'count': items.length}
          },
        '/ai/insights' => {'items': [], 'manual_remaining_today': 3, 'engine': 'basic'},
        '/ai/forecast' => {'enough_data': false, 'message': 'Chưa đủ dữ liệu'},
        _ => <String, dynamic>{},
      };

  @override
  Future<dynamic> delete(String path, {Object? body, Map<String, dynamic>? query}) async {
    deleted.add(path.split('/').last);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('Biểu thức trên bàn phím số lớn', () {
    test('VND: 000, cộng trừ, bấm = gộp kết quả, xóa lùi', () {
      final e = AmountExpr('VND');
      for (final d in ['4', '5']) {
        e.digit(d);
      }
      e.thousand();
      e.op('+');
      e.digit('2');
      e.digit('5');
      e.thousand();
      e.op('-');
      e.op('-');
      e.digit('5');
      e.thousand();
      expect(e.text, '45000+25000-5000');
      expect(e.display, '45.000 + 25.000 − 5.000');
      expect(e.value, 65000);
      e.collapse();
      expect(e.text, '65000');
      e.backspace();
      expect(e.value, 6500);
      e.clear();
      expect(e.value, isNull);
    });

    test('Không cho số 0 đứng đầu, không bắt đầu bằng phép tính; kết quả âm thì bấm = xóa trắng', () {
      final e = AmountExpr('VND');
      e.op('+');
      e.digit('0');
      e.thousand();
      e.digit('7');
      expect(e.text, '7');
      e.op('-');
      e.digit('9');
      expect(e.value, -2);
      e.collapse();
      expect(e.text, '');
    });

    test('USD: dấu phẩy thập phân, tối đa 2 chữ số sau dấu phẩy', () {
      final e = AmountExpr('USD');
      e.comma();
      e.digit('5');
      e.digit('0');
      e.digit('9');
      expect(e.text, '0,50');
      expect(e.value, 50);
      e.op('+');
      e.digit('1');
      e.digit('2');
      expect(e.value, 1250);
      final vnd = AmountExpr('VND')..digit('5')..comma();
      expect(vnd.text, '5', reason: 'VND không có phần thập phân');
    });
  });

  testWidgets('Bàn phím số lớn: bấm phím, cộng nhanh, Xong trả về số tiền', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    int? result;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(onPressed: () async => result = await showAmountPad(c, currency: 'VND'), child: const Text('mở')),
        ),
      ),
    ));
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('pad_done'))).onPressed, isNull, reason: 'chưa nhập thì chưa cho Xong');
    for (final k in ['pad_3', 'pad_5', 'pad_000', 'pad_+', 'pad_quick_20000']) {
      await tester.tap(find.byKey(ValueKey(k)));
      await tester.pump();
    }
    expect(find.text('Xong · 55.000 đ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pad_done')));
    await tester.pumpAndSettle();
    expect(result, 55000);
  });

  testWidgets('Vuốt sang trái để xóa (có Hoàn tác), vuốt sang phải để sửa', (tester) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final api = _Api();
    final cache = SecureCache(Vault());
    final session = Session(tokens: TokenStore(), api: api, vault: Vault(), cache: cache, push: PushService(api))
      ..status = SessionStatus.ready;
    final data = AppData(api, cache);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider<AppData>.value(value: data),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.light), home: const HomeShell()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('shell_bottom_nav')), matching: find.text('Giao dịch')));
    await tester.pumpAndSettle();

    await tester.fling(find.text('Cà phê sữa'), const Offset(-400, 0), 1500);
    await tester.pumpAndSettle();
    expect(api.deleted, ['t2']);
    expect(find.text('Cà phê sữa'), findsNothing);
    expect(find.text('Hoàn tác'), findsOneWidget);

    await tester.fling(find.text('Phở bò'), const Offset(400, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tx_amount')), findsOneWidget, reason: 'mở màn sửa giao dịch');
    expect(api.deleted, ['t2'], reason: 'vuốt sang phải không xóa');
  });
}
