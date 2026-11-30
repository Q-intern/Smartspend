import '../core/currencies.dart';
import '../models/models.dart';

enum WalletTypeFilter {
  all,
  cash,
  bank;

  String get chipLabel => switch (this) {
        WalletTypeFilter.all => 'Tất cả',
        WalletTypeFilter.cash => 'Tiền mặt',
        WalletTypeFilter.bank => 'Ngân hàng',
      };

  String get balanceLabel => switch (this) {
        WalletTypeFilter.all => 'Tổng số dư',
        WalletTypeFilter.cash => 'Số dư tiền mặt',
        WalletTypeFilter.bank => 'Số dư ngân hàng',
      };

  String? get walletTypeCode => switch (this) {
        WalletTypeFilter.all => null,
        WalletTypeFilter.cash => 'cash',
        WalletTypeFilter.bank => 'bank',
      };

  String get emptyWalletHint => switch (this) {
        WalletTypeFilter.all => 'Chưa có ví nào · Thêm ví',
        WalletTypeFilter.cash => 'Chưa có ví tiền mặt · Thêm ví',
        WalletTypeFilter.bank => 'Chưa có ví ngân hàng · Thêm ví',
      };
}

enum OverviewPeriod {
  day,
  month;

  String get segmentLabel => switch (this) {
        OverviewPeriod.day => 'Ngày',
        OverviewPeriod.month => 'Tháng',
      };

  String get incomeLabel => switch (this) {
        OverviewPeriod.day => 'Thu hôm nay',
        OverviewPeriod.month => 'Thu tháng này',
      };

  String get expenseLabel => switch (this) {
        OverviewPeriod.day => 'Chi hôm nay',
        OverviewPeriod.month => 'Chi tháng này',
      };

  String get reportPeriodCode => switch (this) {
        OverviewPeriod.day => 'day',
        OverviewPeriod.month => 'month',
      };
}

class GreetingInfo {
  final String text;
  final bool isNight;
  const GreetingInfo({required this.text, required this.isNight});
}

/// Mục 1: Lời chào theo giờ thiết bị kèm cờ mặt trời / mặt trăng và tên gọi ngắn.
GreetingInfo buildGreeting(DateTime localNow, String? fullName) {
  final h = localNow.hour;
  final String base;
  final bool isNight;
  if (h >= 5 && h <= 10) {
    base = 'Chào buổi sáng';
    isNight = false;
  } else if (h >= 11 && h <= 12) {
    base = 'Chào buổi trưa';
    isNight = false;
  } else if (h >= 13 && h <= 17) {
    base = 'Chào buổi chiều';
    isNight = false;
  } else {
    base = 'Chào buổi tối';
    isNight = true;
  }
  final parts = (fullName ?? '').trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  final shortName = parts.isEmpty ? '' : parts.last;
  return GreetingInfo(
    text: shortName.isEmpty ? base : '$base, $shortName',
    isNight: isNight,
  );
}

class CategorySlice {
  final String? categoryId;
  final String name;
  final String icon;
  final String color;
  final int amount;
  final double percent;
  final int count;
  const CategorySlice({
    required this.categoryId,
    required this.name,
    required this.icon,
    required this.color,
    required this.amount,
    required this.percent,
    required this.count,
  });
}

class CategoryReportData {
  final int total;
  final bool approx;
  final List<CategorySlice> slices;
  final List<CategorySlice> otherCategories;
  const CategoryReportData({
    required this.total,
    required this.approx,
    required this.slices,
    this.otherCategories = const [],
  });

  bool get isEmpty => total <= 0 || slices.isEmpty;
}

class OverviewSnapshot {
  final WalletTypeFilter walletFilter;
  final OverviewPeriod period;
  final DateTime periodStart;
  final DateTime periodEndExclusive;

  final String balanceLabel;
  final int totalBalance;
  final bool balanceApprox;
  final bool hasMatchingWallet;

  final String incomeLabel;
  final String expenseLabel;
  final int income;
  final bool incomeApprox;
  final int expense;
  final bool expenseApprox;
  final int net;
  final bool netApprox;

  final String reportTitle;
  final CategoryReportData report;
  final List<Tx> recentTransactions;

  /// Số ví thuộc loại ngoài Tiền mặt / Ngân hàng (vd Ví điện tử) đang hoạt động.
  final int otherWalletTypeCount;
  /// Số giao dịch thu/chi không xác định được loại ví (chỉ tính trong Tất cả).
  final int legacyTxWithoutWalletTypeCount;

  const OverviewSnapshot({
    required this.walletFilter,
    required this.period,
    required this.periodStart,
    required this.periodEndExclusive,
    required this.balanceLabel,
    required this.totalBalance,
    required this.balanceApprox,
    required this.hasMatchingWallet,
    required this.incomeLabel,
    required this.expenseLabel,
    required this.income,
    required this.incomeApprox,
    required this.expense,
    required this.expenseApprox,
    required this.net,
    required this.netApprox,
    required this.reportTitle,
    required this.report,
    required this.recentTransactions,
    required this.otherWalletTypeCount,
    required this.legacyTxWithoutWalletTypeCount,
  });
}

/// Bộ tính số liệu duy nhất cho toàn bộ màn Tổng quan.
/// Xử lý thống nhất: bộ lọc Loại ví, bộ lọc Ngày | Tháng, cờ "Tính vào tổng tài sản",
/// quy đổi ngoại tệ về VND theo tỷ giá hiện tại, và giao dịch chuyển tiền giữa các ví.
class OverviewCalculator {
  const OverviewCalculator._();

  /// Công thức số dư một ví từ sổ giao dịch:
  /// số dư ban đầu + tổng thu - tổng chi + tiền chuyển đến - tiền chuyển đi.
  static int computeWalletBalance(Wallet w, Iterable<Tx> ledger) {
    var bal = w.initialBalance;
    for (final t in ledger) {
      if (t.deletedAt != null) continue;
      if (t.isTransfer) {
        if (t.walletId == w.id) bal -= t.amount;
        if (t.toWalletId == w.id) bal += (t.toAmount ?? t.amount);
      } else if (t.walletId == w.id) {
        if (t.isIncome) {
          bal += t.amount;
        } else if (t.isExpense) {
          bal -= t.amount;
        }
      }
    }
    return bal;
  }

  static OverviewSnapshot compute({
    required WalletTypeFilter walletFilter,
    required OverviewPeriod period,
    required DateTime now,
    required List<Wallet> wallets,
    required List<Tx> transactions,
    List<Tx>? recentCandidates,
    Map<String, int> currencyRates = const {},
    bool computeWalletBalancesFromLedger = false,
  }) {
    final localNow = now.toLocal();
    final DateTime start;
    final DateTime end;
    if (period == OverviewPeriod.day) {
      start = DateTime(localNow.year, localNow.month, localNow.day);
      end = DateTime(localNow.year, localNow.month, localNow.day + 1);
    } else {
      start = DateTime(localNow.year, localNow.month, 1);
      end = DateTime(localNow.year, localNow.month + 1, 1);
    }

    final walletById = <String, Wallet>{for (final w in wallets) w.id: w};
    final activeWallets = wallets.where((w) => !w.isArchived).toList();
    final otherWalletTypeCount = activeWallets.where((w) => w.type != 'cash' && w.type != 'bank').length;

    bool walletMatchesFilter(Wallet w) => switch (walletFilter) {
          WalletTypeFilter.all => true,
          WalletTypeFilter.cash => w.type == 'cash',
          WalletTypeFilter.bank => w.type == 'bank',
        };

    final matchingWallets = activeWallets.where(walletMatchesFilter).toList();
    final hasMatchingWallet = matchingWallets.isNotEmpty;

    // 1. Tổng số dư: cộng dồn từ trước đến nay, chỉ lấy ví đang BẬT "Tính vào tổng tài sản", không phụ thuộc Ngày | Tháng.
    var totalBalance = 0;
    var balanceApprox = false;
    for (final w in matchingWallets) {
      if (!w.includeInTotal) continue;
      final rawBal = computeWalletBalancesFromLedger ? computeWalletBalance(w, transactions) : w.balance;
      final cur = w.currency.toUpperCase();
      if (cur != 'VND') balanceApprox = true;
      final rate = currencyRates[cur] ?? w.exchangeRateHundredths;
      totalBalance += convertMinorToVnd(rawBal, cur, rate);
    }

    String? resolveWalletType(String? explicitType, String? walletId) {
      if (explicitType != null && explicitType.isNotEmpty) return explicitType;
      if (walletId == null || walletId.isEmpty) return null;
      final wt = walletById[walletId]?.type;
      return (wt != null && wt.isNotEmpty) ? wt : null;
    }

    String resolveCurrency(String? explicitCur, String? walletId) {
      if (explicitCur != null && explicitCur.isNotEmpty) return explicitCur.toUpperCase();
      if (walletId != null) {
        final wc = walletById[walletId]?.currency;
        if (wc != null && wc.isNotEmpty) return wc.toUpperCase();
      }
      return 'VND';
    }

    // 2. Thu / Chi, Chênh lệch và Báo cáo:
    // - Lọc theo Loại ví và Kỳ (Ngày | Tháng)
    // - VẪN TÍNH ví tắt "Tính vào tổng tài sản"
    // - KHÔNG tính chuyển tiền giữa các ví và giao dịch hệ thống (Số dư ban đầu, Điều chỉnh số dư)
    var income = 0;
    var expense = 0;
    var incomeApprox = false;
    var expenseApprox = false;
    var legacyWithoutType = 0;
    final catMap = <String, _CatAcc>{};

    for (final t in transactions) {
      if (t.deletedAt != null) continue;
      if (t.isTransfer || t.source == 'system') continue;
      if (!t.isIncome && !t.isExpense) continue;

      final wType = resolveWalletType(t.walletType, t.walletId);
      if (wType == null) legacyWithoutType++;

      final matchesType = switch (walletFilter) {
        WalletTypeFilter.all => true,
        WalletTypeFilter.cash => wType == 'cash',
        WalletTypeFilter.bank => wType == 'bank',
      };
      if (!matchesType) continue;

      final localAt = t.occurredAt.toLocal();
      if (localAt.isBefore(start) || !localAt.isBefore(end)) continue;

      final cur = resolveCurrency(t.walletCurrency, t.walletId);
      final rate = currencyRates[cur] ?? walletById[t.walletId]?.exchangeRateHundredths;
      final vndAmt = convertMinorToVnd(t.amount, cur, rate);

      if (t.isIncome) {
        income += vndAmt;
        if (cur != 'VND') incomeApprox = true;
      } else {
        expense += vndAmt;
        if (cur != 'VND') expenseApprox = true;
        final key = t.categoryId.isNotEmpty ? t.categoryId : t.categoryName;
        final acc = catMap.putIfAbsent(
          key,
          () => _CatAcc(
            categoryId: t.categoryId.isEmpty ? null : t.categoryId,
            name: t.categoryName.isEmpty ? 'Chi khác' : t.categoryName,
            icon: t.categoryIcon,
            color: t.categoryColor,
          ),
        );
        acc.amount += vndAmt;
        acc.count += 1;
      }
    }

    final net = income - expense;
    final netApprox = incomeApprox || expenseApprox;

    // 3. Báo cáo danh mục (donut + %, gộp < 3% vào "Khác", tránh chia cho 0 khi expense == 0).
    CategoryReportData report;
    if (expense <= 0 || catMap.isEmpty) {
      report = CategoryReportData(total: 0, approx: expenseApprox, slices: const []);
    } else {
      final sorted = catMap.values.where((c) => c.amount > 0).toList()
        ..sort((a, b) => b.amount.compareTo(a.amount));
      final mainSlices = <CategorySlice>[];
      final otherCats = <CategorySlice>[];
      for (final c in sorted) {
        final pct = double.parse((c.amount * 100.0 / expense).toStringAsFixed(1));
        final slice = CategorySlice(
          categoryId: c.categoryId,
          name: c.name,
          icon: c.icon,
          color: c.color,
          amount: c.amount,
          percent: pct,
          count: c.count,
        );
        if (pct < 3.0) {
          otherCats.add(slice);
        } else {
          mainSlices.add(slice);
        }
      }
      if (otherCats.isNotEmpty) {
        final otherAmt = otherCats.fold<int>(0, (s, x) => s + x.amount);
        final otherCount = otherCats.fold<int>(0, (s, x) => s + x.count);
        final otherPct = double.parse((otherAmt * 100.0 / expense).toStringAsFixed(1));
        mainSlices.add(CategorySlice(
          categoryId: null,
          name: 'Khác',
          icon: 'dots',
          color: '#9E9E9E',
          amount: otherAmt,
          percent: otherPct,
          count: otherCount,
        ));
      }
      report = CategoryReportData(
        total: expense,
        approx: expenseApprox,
        slices: mainSlices,
        otherCategories: otherCats,
      );
    }

    final baseReportTitle = period == OverviewPeriod.day ? 'Báo cáo hôm nay' : 'Báo cáo tháng này';
    final reportTitle = walletFilter == WalletTypeFilter.all
        ? baseReportTitle
        : '$baseReportTitle · ${walletFilter.chipLabel}';

    // 4. Giao dịch gần đây: lọc theo Loại ví (chuyển tiền xét cả 2 đầu), KHÔNG lọc theo Ngày | Tháng,
    // vẫn hiện ví tắt "Tính vào tổng tài sản", hiện chuyển tiền thành 1 dòng riêng.
    final sourceRecent = recentCandidates ?? transactions;
    final seenIds = <String>{};
    final filteredRecent = <Tx>[];
    for (final t in sourceRecent) {
      if (t.deletedAt != null) continue;
      if (!seenIds.add(t.id)) continue;
      final bool matches;
      if (walletFilter == WalletTypeFilter.all) {
        matches = true;
      } else {
        final target = walletFilter.walletTypeCode!;
        if (t.isTransfer) {
          final fromType = resolveWalletType(t.walletType, t.walletId);
          final toType = resolveWalletType(t.toWalletType, t.toWalletId);
          matches = fromType == target || toType == target;
        } else {
          final wType = resolveWalletType(t.walletType, t.walletId);
          matches = wType == target;
        }
      }
      if (matches) filteredRecent.add(t);
    }
    filteredRecent.sort((a, b) {
      final cmp = b.occurredAt.compareTo(a.occurredAt);
      return cmp != 0 ? cmp : b.id.compareTo(a.id);
    });

    return OverviewSnapshot(
      walletFilter: walletFilter,
      period: period,
      periodStart: start,
      periodEndExclusive: end,
      balanceLabel: walletFilter.balanceLabel,
      totalBalance: totalBalance,
      balanceApprox: balanceApprox,
      hasMatchingWallet: hasMatchingWallet,
      incomeLabel: period.incomeLabel,
      expenseLabel: period.expenseLabel,
      income: income,
      incomeApprox: incomeApprox,
      expense: expense,
      expenseApprox: expenseApprox,
      net: net,
      netApprox: netApprox,
      reportTitle: reportTitle,
      report: report,
      recentTransactions: filteredRecent.take(5).toList(),
      otherWalletTypeCount: otherWalletTypeCount,
      legacyTxWithoutWalletTypeCount: legacyWithoutType,
    );
  }
}

class _CatAcc {
  final String? categoryId;
  final String name;
  final String icon;
  final String color;
  int amount = 0;
  int count = 0;
  _CatAcc({
    required this.categoryId,
    required this.name,
    required this.icon,
    required this.color,
  });
}
