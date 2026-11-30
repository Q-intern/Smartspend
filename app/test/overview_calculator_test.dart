import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:smartspend/core/currencies.dart';
import 'package:smartspend/models/models.dart';
import 'package:smartspend/state/overview_calculator.dart';

void main() {
  setUpAll(() => initializeDateFormatting('vi'));

  group('OverviewCalculator - 6 tổ hợp bộ lọc & bảng quy tắc', () {
    final now = DateTime(2026, 11, 15, 14, 30);

    final wallets = <Wallet>[
      const Wallet(id: 'w_cash', name: 'Tiền mặt', type: 'cash', initialBalance: 1000000),
      const Wallet(id: 'w_bank', name: 'Vietcombank', type: 'bank', initialBalance: 5000000),
      const Wallet(id: 'w_ewallet', name: 'MoMo', type: 'ewallet', initialBalance: 300000),
    ];

    final txs = <Tx>[
      // Hôm nay (15/11) - Tiền mặt
      Tx(
        id: 't1',
        type: 'expense',
        amount: 50000,
        occurredAt: DateTime(2026, 11, 15, 8, 0),
        walletId: 'w_cash',
        walletName: 'Tiền mặt',
        walletType: 'cash',
        categoryId: 'c_food',
        categoryName: 'Ăn uống',
        categoryIcon: 'food',
        categoryColor: '#D9822B',
      ),
      Tx(
        id: 't2',
        type: 'income',
        amount: 200000,
        occurredAt: DateTime(2026, 11, 15, 10, 0),
        walletId: 'w_cash',
        walletName: 'Tiền mặt',
        walletType: 'cash',
        categoryId: 'c_gift',
        categoryName: 'Thu khác',
      ),
      // Đầu tháng (05/11) - Ngân hàng
      Tx(
        id: 't3',
        type: 'income',
        amount: 15000000,
        occurredAt: DateTime(2026, 11, 5, 9, 0),
        walletId: 'w_bank',
        walletName: 'Vietcombank',
        walletType: 'bank',
        categoryId: 'c_sal',
        categoryName: 'Lương',
      ),
      Tx(
        id: 't4',
        type: 'expense',
        amount: 3500000,
        occurredAt: DateTime(2026, 11, 5, 12, 0),
        walletId: 'w_bank',
        walletName: 'Vietcombank',
        walletType: 'bank',
        categoryId: 'c_home',
        categoryName: 'Nhà ở',
        categoryIcon: 'home',
        categoryColor: '#5D7A6E',
      ),
      // Hôm nay (15/11) - Ngân hàng
      Tx(
        id: 't5',
        type: 'expense',
        amount: 120000,
        occurredAt: DateTime(2026, 11, 15, 13, 0),
        walletId: 'w_bank',
        walletName: 'Vietcombank',
        walletType: 'bank',
        categoryId: 'c_food',
        categoryName: 'Ăn uống',
        categoryIcon: 'food',
        categoryColor: '#D9822B',
      ),
      // Ví điện tử (loại khác: chỉ tính trong Tất cả)
      Tx(
        id: 't6',
        type: 'expense',
        amount: 80000,
        occurredAt: DateTime(2026, 11, 15, 9, 30),
        walletId: 'w_ewallet',
        walletName: 'MoMo',
        walletType: 'ewallet',
        categoryId: 'c_car',
        categoryName: 'Đi lại',
        categoryIcon: 'car',
        categoryColor: '#3B7DD8',
      ),
    ];

    OverviewSnapshot calc(WalletTypeFilter wf, OverviewPeriod p) => OverviewCalculator.compute(
          walletFilter: wf,
          period: p,
          now: now,
          wallets: wallets,
          transactions: txs,
          computeWalletBalancesFromLedger: true,
        );

    test('đủ 6 tổ hợp (3 loại ví × Ngày/Tháng), Tổng số dư không đổi theo kỳ và Chênh lệch luôn = Thu - Chi', () {
      final allDay = calc(WalletTypeFilter.all, OverviewPeriod.day);
      final allMonth = calc(WalletTypeFilter.all, OverviewPeriod.month);
      final cashDay = calc(WalletTypeFilter.cash, OverviewPeriod.day);
      final cashMonth = calc(WalletTypeFilter.cash, OverviewPeriod.month);
      final bankDay = calc(WalletTypeFilter.bank, OverviewPeriod.day);
      final bankMonth = calc(WalletTypeFilter.bank, OverviewPeriod.month);

      // Số dư từng ví cộng dồn:
      // cash: 1.000.000 + 200.000 - 50.000 = 1.150.000
      // bank: 5.000.000 + 15.000.000 - 3.500.000 - 120.000 = 16.380.000
      // ewallet: 300.000 - 80.000 = 220.000
      // tổng tất cả: 17.750.000
      expect(allDay.totalBalance, 17750000);
      expect(allMonth.totalBalance, 17750000, reason: 'Tổng số dư không đổi khi đổi Ngày | Tháng');
      expect(cashDay.totalBalance, 1150000);
      expect(cashMonth.totalBalance, 1150000);
      expect(bankDay.totalBalance, 16380000);
      expect(bankMonth.totalBalance, 16380000);

      // Kiểm tra nhãn số dư và nhãn báo cáo của 6 tổ hợp
      expect(allDay.balanceLabel, 'Tổng số dư');
      expect(cashDay.balanceLabel, 'Số dư tiền mặt');
      expect(bankDay.balanceLabel, 'Số dư ngân hàng');
      expect(allDay.reportTitle, 'Báo cáo hôm nay');
      expect(allMonth.reportTitle, 'Báo cáo tháng này');
      expect(cashDay.reportTitle, 'Báo cáo hôm nay · Tiền mặt');
      expect(bankMonth.reportTitle, 'Báo cáo tháng này · Ngân hàng');

      // 1. Tất cả × Ngày: thu 200k, chi 50k + 120k + 80k = 250k
      expect(allDay.income, 200000);
      expect(allDay.expense, 250000);
      expect(allDay.net, -50000);

      // 2. Tất cả × Tháng: thu 15.200k, chi 3.750k
      expect(allMonth.income, 15200000);
      expect(allMonth.expense, 3750000);
      expect(allMonth.net, 11450000);

      // 3. Tiền mặt × Ngày: thu 200k, chi 50k
      expect(cashDay.income, 200000);
      expect(cashDay.expense, 50000);
      expect(cashDay.net, 150000);

      // 4. Tiền mặt × Tháng: thu 200k, chi 50k
      expect(cashMonth.income, 200000);
      expect(cashMonth.expense, 50000);
      expect(cashMonth.net, 150000);

      // 5. Ngân hàng × Ngày: thu 0, chi 120k
      expect(bankDay.income, 0);
      expect(bankDay.expense, 120000);
      expect(bankDay.net, -120000);

      // 6. Ngân hàng × Tháng: thu 15.000k, chi 3.620k
      expect(bankMonth.income, 15000000);
      expect(bankMonth.expense, 3620000);
      expect(bankMonth.net, 11380000);

      for (final snap in [allDay, allMonth, cashDay, cashMonth, bankDay, bankMonth]) {
        expect(snap.net, snap.income - snap.expense, reason: 'Chênh lệch luôn = Thu - Chi');
      }

      // Giao dịch gần đây không đổi khi đổi Ngày | Tháng
      expect(allDay.recentTransactions.map((t) => t.id), allMonth.recentTransactions.map((t) => t.id));
      expect(cashDay.recentTransactions.map((t) => t.id), cashMonth.recentTransactions.map((t) => t.id));
      expect(bankDay.recentTransactions.map((t) => t.id), bankMonth.recentTransactions.map((t) => t.id));
      expect(allDay.otherWalletTypeCount, 1);
    });

    test('tổ hợp không có dữ liệu: số dư 0, báo cáo rỗng, không lỗi chia cho 0', () {
      final snap = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.bank,
        period: OverviewPeriod.day,
        now: now,
        wallets: const [Wallet(id: 'w1', name: 'Tiền mặt', type: 'cash', balance: 500000)],
        transactions: const [],
      );
      expect(snap.hasMatchingWallet, false);
      expect(snap.totalBalance, 0);
      expect(snap.income, 0);
      expect(snap.expense, 0);
      expect(snap.net, 0);
      expect(snap.report.isEmpty, true);
      expect(snap.report.total, 0);
      expect(snap.report.slices, isEmpty);
      expect(snap.recentTransactions, isEmpty);
    });

    test('ranh giới 00:00 và ngày 1 hằng tháng', () {
      final currentNow = DateTime(2026, 11, 1, 10, 0);
      final w = [const Wallet(id: 'w1', name: 'Tiền mặt', type: 'cash', balance: 1000000)];
      final boundaryTxs = [
        // 23:59:59 ngày cuối tháng trước -> ngoài cả Ngày và Tháng
        Tx(
          id: 'prev_month',
          type: 'expense',
          amount: 99000,
          occurredAt: DateTime(2026, 10, 31, 23, 59, 59, 999),
          walletId: 'w1',
          walletType: 'cash',
          categoryId: 'c1',
          categoryName: 'Ăn uống',
        ),
        // Đúng 00:00:00 ngày 01/11 -> nằm trong cả Ngày (01/11) và Tháng (11)
        Tx(
          id: 'exact_midnight_day1',
          type: 'expense',
          amount: 45000,
          occurredAt: DateTime(2026, 11, 1, 0, 0, 0, 0),
          walletId: 'w1',
          walletType: 'cash',
          categoryId: 'c1',
          categoryName: 'Ăn uống',
        ),
      ];

      final daySnap = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.day,
        now: currentNow,
        wallets: w,
        transactions: boundaryTxs,
      );
      final monthSnap = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.month,
        now: currentNow,
        wallets: w,
        transactions: boundaryTxs,
      );
      expect(daySnap.expense, 45000);
      expect(monthSnap.expense, 45000);

      // Sang ngày 02/11 lúc 00:00:00 -> giao dịch ngày 01/11 không còn nằm trong Ngày, nhưng vẫn nằm trong Tháng
      final nextDayNow = DateTime(2026, 11, 2, 0, 0, 0);
      final day2Snap = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.day,
        now: nextDayNow,
        wallets: w,
        transactions: boundaryTxs,
      );
      final month2Snap = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.month,
        now: nextDayNow,
        wallets: w,
        transactions: boundaryTxs,
      );
      expect(day2Snap.expense, 0);
      expect(month2Snap.expense, 45000);
    });

    test('giao dịch cũ chưa có loại ví: chỉ tính trong Tất cả, không tính trong Tiền mặt hay Ngân hàng', () {
      final w = [const Wallet(id: 'w1', name: 'Tiền mặt', type: 'cash', balance: 500000)];
      final legacyTx = Tx(
        id: 'legacy_1',
        type: 'expense',
        amount: 75000,
        occurredAt: DateTime(2026, 11, 15, 11, 0),
        walletId: 'unknown_wallet',
        walletType: null,
        categoryId: 'c1',
        categoryName: 'Ăn uống',
      );
      final all = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.month,
        now: now,
        wallets: w,
        transactions: [legacyTx],
      );
      final cash = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.cash,
        period: OverviewPeriod.month,
        now: now,
        wallets: w,
        transactions: [legacyTx],
      );
      final bank = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.bank,
        period: OverviewPeriod.month,
        now: now,
        wallets: w,
        transactions: [legacyTx],
      );

      expect(all.expense, 75000);
      expect(all.legacyTxWithoutWalletTypeCount, 1);
      expect(all.recentTransactions.length, 1);
      expect(cash.expense, 0);
      expect(cash.recentTransactions, isEmpty);
      expect(bank.expense, 0);
      expect(bank.recentTransactions, isEmpty);
    });

    test('ví tắt "Tính vào tổng tài sản": loại khỏi Tổng số dư nhưng vẫn tính Thu/Chi/Chênh lệch/Báo cáo/Gần đây', () {
      final ws = [
        const Wallet(id: 'w_on', name: 'Ví chính', type: 'bank', balance: 2000000, includeInTotal: true),
        const Wallet(id: 'w_off', name: 'Quỹ tiết kiệm', type: 'bank', balance: 10000000, includeInTotal: false),
      ];
      final list = [
        Tx(
          id: 'tx_off_exp',
          type: 'expense',
          amount: 300000,
          occurredAt: DateTime(2026, 11, 15, 10, 0),
          walletId: 'w_off',
          walletType: 'bank',
          categoryId: 'c1',
          categoryName: 'Mua sắm',
        ),
        Tx(
          id: 'tx_off_inc',
          type: 'income',
          amount: 500000,
          occurredAt: DateTime(2026, 11, 15, 11, 0),
          walletId: 'w_off',
          walletType: 'bank',
          categoryId: 'c2',
          categoryName: 'Thưởng',
        ),
      ];

      final snap = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.bank,
        period: OverviewPeriod.month,
        now: now,
        wallets: ws,
        transactions: list,
      );
      expect(snap.totalBalance, 2000000, reason: 'Quỹ tiết kiệm tắt includeInTotal không cộng vào Tổng số dư');
      expect(snap.income, 500000, reason: 'Thu của ví tắt includeInTotal vẫn tính');
      expect(snap.expense, 300000, reason: 'Chi của ví tắt includeInTotal vẫn tính');
      expect(snap.net, 200000);
      expect(snap.report.total, 300000);
      expect(snap.recentTransactions.length, 2);
    });

    test('chuyển tiền (cùng tiền tệ, khác tiền tệ, một đầu tắt "tính vào tổng") đúng như bảng quy tắc', () {
      // Ví Tiền mặt VND (includeInTotal: true, đầu kỳ 2.000.000đ)
      // Ví Ngân hàng VND (includeInTotal: true, đầu kỳ 3.000.000đ)
      // Ví Tiết kiệm USD (includeInTotal: false, đầu kỳ 0$, tỷ giá 1 USD = 25.000₫ -> rateHundredths = 2.500.000)
      final ws = [
        const Wallet(id: 'w_cash', name: 'Tiền mặt', type: 'cash', currency: 'VND', initialBalance: 2000000, includeInTotal: true),
        const Wallet(id: 'w_bank', name: 'Ngân hàng', type: 'bank', currency: 'VND', initialBalance: 3000000, includeInTotal: true),
        const Wallet(
          id: 'w_usd_off',
          name: 'Tiết kiệm USD',
          type: 'bank',
          currency: 'USD',
          initialBalance: 0,
          includeInTotal: false,
          exchangeRateHundredths: 2500000,
        ),
      ];
      final rates = {'USD': 2500000};

      // Bước 1: chuyển 500.000đ từ Ngân hàng sang Tiền mặt (cùng tiền tệ, cả hai đều BẬT tính vào tổng)
      final transferSame = Tx(
        id: 'tr_same',
        type: 'transfer',
        amount: 500000,
        toAmount: 500000,
        occurredAt: DateTime(2026, 11, 15, 9, 0),
        walletId: 'w_bank',
        walletName: 'Ngân hàng',
        walletType: 'bank',
        walletCurrency: 'VND',
        toWalletId: 'w_cash',
        toWalletName: 'Tiền mặt',
        toWalletType: 'cash',
        toWalletCurrency: 'VND',
      );

      final afterSameAll = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.month,
        now: now,
        wallets: ws,
        transactions: [transferSame],
        currencyRates: rates,
        computeWalletBalancesFromLedger: true,
      );
      expect(afterSameAll.totalBalance, 5000000, reason: 'Chuyển giữa 2 ví cùng bật tính vào tổng: Tổng số dư Tất cả không đổi');
      expect(afterSameAll.income, 0, reason: 'Chuyển tiền không tính vào Thu');
      expect(afterSameAll.expense, 0, reason: 'Chuyển tiền không tính vào Chi');
      expect(afterSameAll.net, 0, reason: 'Chuyển tiền không tính vào Chênh lệch');
      expect(afterSameAll.report.isEmpty, true, reason: 'Chuyển tiền không tính vào Báo cáo');
      expect(afterSameAll.recentTransactions.length, 1, reason: 'Hiện đúng 1 dòng chuyển tiền');

      // Lọc theo từng đầu ví: cả Tiền mặt và Ngân hàng đều thấy dòng chuyển tiền này và số dư từng bên đã đổi
      final afterSameCash = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.cash,
        period: OverviewPeriod.month,
        now: now,
        wallets: ws,
        transactions: [transferSame],
        currencyRates: rates,
        computeWalletBalancesFromLedger: true,
      );
      final afterSameBank = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.bank,
        period: OverviewPeriod.month,
        now: now,
        wallets: ws,
        transactions: [transferSame],
        currencyRates: rates,
        computeWalletBalancesFromLedger: true,
      );
      expect(afterSameCash.totalBalance, 2500000);
      expect(afterSameBank.totalBalance, 2500000);
      expect(afterSameCash.recentTransactions.single.id, 'tr_same');
      expect(afterSameBank.recentTransactions.single.id, 'tr_same');

      // Bước 2: chuyển 1.000.000đ từ Ngân hàng sang ví USD đang TẮT "Tính vào tổng tài sản", nhận 40,00 USD (4000 cents)
      final transferToExcludedUsd = Tx(
        id: 'tr_cross_out',
        type: 'transfer',
        amount: 1000000,
        toAmount: 4000, // $40.00
        occurredAt: DateTime(2026, 11, 15, 10, 0),
        walletId: 'w_bank',
        walletName: 'Ngân hàng',
        walletType: 'bank',
        walletCurrency: 'VND',
        toWalletId: 'w_usd_off',
        toWalletName: 'Tiết kiệm USD',
        toWalletType: 'bank',
        toWalletCurrency: 'USD',
      );

      expect(OverviewCalculator.computeWalletBalance(ws[2], [transferSame, transferToExcludedUsd]), 4000);
      final afterOut = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.month,
        now: now,
        wallets: ws,
        transactions: [transferSame, transferToExcludedUsd],
        currencyRates: rates,
        computeWalletBalancesFromLedger: true,
      );
      expect(afterOut.totalBalance, 4000000, reason: 'Chuyển sang ví tắt tính vào tổng làm Tổng số dư giảm đúng 1.000.000đ');
      expect(afterOut.income, 0);
      expect(afterOut.expense, 0);

      // Bước 3: chuyển ngược 10,00 USD (1000 cents) từ ví USD tắt tính vào tổng về Tiền mặt nhận 250.000đ
      final transferBackIn = Tx(
        id: 'tr_cross_in',
        type: 'transfer',
        amount: 1000, // $10.00
        toAmount: 250000,
        occurredAt: DateTime(2026, 11, 15, 11, 0),
        walletId: 'w_usd_off',
        walletName: 'Tiết kiệm USD',
        walletType: 'bank',
        walletCurrency: 'USD',
        toWalletId: 'w_cash',
        toWalletName: 'Tiền mặt',
        toWalletType: 'cash',
        toWalletCurrency: 'VND',
      );
      final afterIn = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.month,
        now: now,
        wallets: ws,
        transactions: [transferSame, transferToExcludedUsd, transferBackIn],
        currencyRates: rates,
        computeWalletBalancesFromLedger: true,
      );
      expect(afterIn.totalBalance, 4250000, reason: 'Chuyển từ ví tắt tính vào tổng về ví bật làm Tổng số dư tăng 250.000đ');
      expect(OverviewCalculator.computeWalletBalance(ws[2], [transferSame, transferToExcludedUsd, transferBackIn]), 3000);
    });

    test('ví ngoại tệ được quy đổi đúng tỷ giá sang VND và đánh dấu cờ xấp xỉ (≈)', () {
      // 1 USD = 25.400₫ (rateHundredths = 2.540.000); 1 JPY = 170₫ (rateHundredths = 17.000)
      final rates = {'USD': 2540000, 'JPY': 17000};
      final ws = [
        const Wallet(id: 'w_vnd', name: 'Tiền mặt', type: 'cash', currency: 'VND', balance: 500000),
        const Wallet(id: 'w_usd', name: 'Thẻ USD', type: 'bank', currency: 'USD', balance: 1050), // $10.50 = 266.700₫
        const Wallet(id: 'w_jpy', name: 'Ví Nhật', type: 'cash', currency: 'JPY', balance: 2000), // 2000¥ = 340.000₫
      ];
      final list = [
        Tx(
          id: 'u1',
          type: 'expense',
          amount: 2000, // $20.00 = 508.000₫
          occurredAt: DateTime(2026, 11, 15, 12, 0),
          walletId: 'w_usd',
          walletType: 'bank',
          walletCurrency: 'USD',
          categoryId: 'c1',
          categoryName: 'Mua sắm',
        ),
        Tx(
          id: 'v1',
          type: 'income',
          amount: 100000,
          occurredAt: DateTime(2026, 11, 15, 9, 0),
          walletId: 'w_vnd',
          walletType: 'cash',
          walletCurrency: 'VND',
          categoryId: 'c2',
          categoryName: 'Thu khác',
        ),
      ];

      final all = OverviewCalculator.compute(
        walletFilter: WalletTypeFilter.all,
        period: OverviewPeriod.day,
        now: now,
        wallets: ws,
        transactions: list,
        currencyRates: rates,
      );
      expect(all.totalBalance, 500000 + 266700 + 340000);
      expect(all.balanceApprox, true);
      expect(all.income, 100000);
      expect(all.incomeApprox, false, reason: 'Thu chỉ có VND nên không cần ≈');
      expect(all.expense, 508000);
      expect(all.expenseApprox, true, reason: 'Chi có USD nên có ≈');
      expect(all.net, 100000 - 508000);
      expect(all.netApprox, true);
      expect(all.report.total, 508000);
      expect(all.report.approx, true);
    });
  });

  group('Lời chào theo giờ & Định dạng đa tiền tệ', () {
    test('mốc giờ lời chào và cắt tên ngắn', () {
      expect(buildGreeting(DateTime(2026, 11, 30, 5, 0), 'Nguyễn Văn Quý').text, 'Chào buổi sáng, Quý');
      expect(buildGreeting(DateTime(2026, 11, 30, 10, 59), 'Quý').isNight, false);
      expect(buildGreeting(DateTime(2026, 11, 30, 11, 0), 'Nguyễn Văn Quý').text, 'Chào buổi trưa, Quý');
      expect(buildGreeting(DateTime(2026, 11, 30, 12, 59), '').text, 'Chào buổi trưa');
      expect(buildGreeting(DateTime(2026, 11, 30, 13, 0), 'Quý').text, 'Chào buổi chiều, Quý');
      expect(buildGreeting(DateTime(2026, 11, 30, 17, 59), null).text, 'Chào buổi chiều');
      final evening = buildGreeting(DateTime(2026, 11, 30, 18, 0), 'Trần Quý');
      expect(evening.text, 'Chào buổi tối, Quý');
      expect(evening.isNight, true);
      expect(buildGreeting(DateTime(2026, 11, 30, 4, 59), 'Quý').isNight, true);
    });

    test('định dạng, phân tích và bộ nhập số tiền cho VND, JPY, USD', () {
      expect(formatCurrency(1250000, currency: 'VND'), '1.250.000đ');
      expect(formatCurrency(1250000, currency: 'VND', approx: true), '≈ 1.250.000đ');
      expect(formatCurrency(12550, currency: 'USD'), r'125,50 $');
      expect(formatCurrency(15000, currency: 'JPY'), '15.000 ¥');

      expect(parseCurrencyInput('1.250,50', 'USD'), 125050);
      expect(parseCurrencyInput('12,5', 'USD'), 1250);
      expect(parseCurrencyInput('12.50', 'USD'), 1250);
      expect(parseCurrencyInput('50.000', 'VND'), 50000);

      final usdFmt = CurrencyInputFormatter('USD');
      var v = usdFmt.formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: '1250'));
      expect(v.text, '1.250');
      v = usdFmt.formatEditUpdate(v, const TextEditingValue(text: '1.250.'));
      expect(v.text, '1.250,', reason: 'gõ dấu chấm ở cuối tự chuyển sang dấu phẩy thập phân');
      v = usdFmt.formatEditUpdate(v, const TextEditingValue(text: '1.250,509'));
      expect(v.text, '1.250,50', reason: 'USD tối đa 2 chữ số lẻ');

      final rates = {'USD': 2500000, 'EUR': 2700000};
      expect(convertBetweenCurrencies(1000, fromCurrency: 'USD', toCurrency: 'VND', rates: rates), 250000);
      expect(convertBetweenCurrencies(250000, fromCurrency: 'VND', toCurrency: 'USD', rates: rates), 1000);
      expect(convertBetweenCurrencies(2700, fromCurrency: 'USD', toCurrency: 'EUR', rates: rates), 2500);
    });
  });
}
