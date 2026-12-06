import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/currencies.dart';
import '../core/secure_cache.dart';
import '../models/models.dart';
import 'overview_calculator.dart';

/// Dữ liệu dùng chung giữa các màn hình: ví, tỷ giá, danh mục, tổng quan, ngân sách, cài đặt,
/// cùng trạng thái 2 bộ lọc của màn Tổng quan (giữ khi đổi tab, về mặc định Tất cả + Tháng khi mở lại app).
class AppData extends ChangeNotifier {
  final ApiClient api;
  final SecureCache cache;
  void Function(Map<String, dynamic> me)? onProfileLoaded;
  void Function(bool granted)? onPushConsentLoaded;

  AppData(this.api, this.cache);

  Map<String, dynamic>? me;
  List<Wallet> wallets = [];
  Map<String, int> currencyRates = {};
  int totalBalance = 0;
  bool totalApprox = false;
  List<TxCategory> categories = [];
  Map<String, dynamic>? overview;
  List<Tx> overviewMonthTxs = [];
  List<Tx> overviewRecentPool = [];
  List<Budget> budgets = [];
  Map<String, dynamic> settings = {};
  int unreadAlerts = 0;
  bool offline = false;
  bool loading = false;
  bool hideAmounts = false;

  /// Hai bộ lọc độc lập của màn Tổng quan (nằm chung một chỗ quản lý state).
  WalletTypeFilter overviewWalletFilter = WalletTypeFilter.all;
  OverviewPeriod overviewPeriod = OverviewPeriod.month;

  /// Tăng mỗi khi giao dịch thay đổi để các màn hình danh sách tự tải lại.
  int txVersion = 0;
  /// Tăng mỗi lần tải lại số liệu tổng quan thành công.
  int refreshVersion = 0;
  String? lastUploadError;

  void setOverviewWalletFilter(WalletTypeFilter f) {
    if (overviewWalletFilter == f) return;
    overviewWalletFilter = f;
    notifyListeners();
  }

  void setOverviewPeriod(OverviewPeriod p) {
    if (overviewPeriod == p) return;
    overviewPeriod = p;
    notifyListeners();
  }

  /// Tính toàn bộ số liệu hiển thị của màn Tổng quan qua lớp duy nhất [OverviewCalculator].
  OverviewSnapshot computeOverview([DateTime? now]) => OverviewCalculator.compute(
        walletFilter: overviewWalletFilter,
        period: overviewPeriod,
        now: now ?? DateTime.now(),
        wallets: wallets,
        transactions: overviewMonthTxs,
        recentCandidates: overviewRecentPool.isNotEmpty ? overviewRecentPool : overviewMonthTxs,
        currencyRates: currencyRates,
      );

  void toggleHide() {
    hideAmounts = !hideAmounts;
    notifyListeners();
    // Lưu vào bộ nhớ đệm mã hóa của phiên để mở lại app vẫn giữ (đăng xuất thì bị xóa cùng dữ liệu đệm).
    cache.putJson('hide_amounts', hideAmounts).catchError((_) {});
  }

  void applyLocalSetting(String key, Object? value) {
    settings = {...settings, key: value};
    notifyListeners();
  }

  void applyUpdatedMe(Map<String, dynamic> updated) {
    me = updated;
    notifyListeners();
  }

  List<Wallet> get activeWallets => wallets.where((w) => !w.isArchived).toList();
  /// Ví chọn sẵn khi người dùng chưa chọn: ví VND đầu tiên (số tiền AI đọc và số nhập nhanh đều là đồng),
  /// không có ví VND thì lấy ví đầu tiên.
  Wallet? get defaultWallet {
    final active = activeWallets;
    return active.where((w) => w.currency == baseCurrency).firstOrNull ?? active.firstOrNull;
  }
  Wallet? walletById(String? id) => wallets.where((w) => w.id == id).firstOrNull;
  TxCategory? categoryById(String? id) => categories.where((c) => c.id == id).firstOrNull;
  List<TxCategory> visibleCategories(String type) =>
      categories.where((c) => c.type == type && !c.isHidden).toList();

  Future<void> loadAll() async {
    loading = true;
    try {
      final h = await cache.getJson('hide_amounts');
      if (h is bool) hideAmounts = h;
    } catch (_) {}
    notifyListeners();
    try {
      final r = await Future.wait([
        api.get('/me'),
        api.get('/wallets'),
        api.get('/categories', query: {'include_hidden': 'true'}),
        api.get('/reports/overview'),
        api.get('/budgets'),
        api.get('/settings'),
      ]);
      _apply(r[0], r[1], r[2], r[3], r[4], r[5]);
      offline = false;
      refreshVersion++;
      await cache.putJson('app_data', r);
    } on ApiException catch (e) {
      if (e.code == 'offline') {
        final c = await cache.getJson('app_data');
        if (c is List && c.length == 6) _apply(c[0], c[1], c[2], c[3], c[4], c[5]);
        offline = true;
      } else {
        rethrow;
      }
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void _applyWallets(dynamic w) {
    wallets = (w['items'] as List).map((e) => Wallet.fromJson(Map<String, dynamic>.from(e))).toList();
    totalBalance = (w['total_balance'] as num).toInt();
    totalApprox = w['total_approx'] == true;
    final rawRates = w['rates'];
    if (rawRates is Map) {
      currencyRates = {
        for (final e in rawRates.entries) '${e.key}'.toUpperCase(): (e.value as num).toInt(),
      };
    } else {
      currencyRates = {
        for (final x in wallets)
          if (x.currency != 'VND' && x.exchangeRateHundredths != null) x.currency: x.exchangeRateHundredths!,
      };
    }
  }

  void _applyOverview(dynamic o) {
    final map = Map<String, dynamic>.from(o);
    overview = map;
    unreadAlerts = (map['unread_alerts'] as num?)?.toInt() ?? 0;
    final mTxs = map['month_transactions'] as List?;
    final rPool = map['recent_pool'] as List?;
    final rFallback = map['recent_transactions'] as List?;
    overviewMonthTxs = (mTxs ?? const []).map((e) => Tx.fromJson(Map<String, dynamic>.from(e))).toList();
    overviewRecentPool = (rPool ?? rFallback ?? const []).map((e) => Tx.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  void _apply(dynamic meJ, dynamic w, dynamic c, dynamic o, dynamic b, dynamic s) {
    me = Map<String, dynamic>.from(meJ);
    _applyWallets(w);
    categories = (c['items'] as List).map((e) => TxCategory.fromJson(Map<String, dynamic>.from(e))).toList();
    _applyOverview(o);
    budgets = (b['items'] as List).map((e) => Budget.fromJson(Map<String, dynamic>.from(e))).toList();
    settings = Map<String, dynamic>.from(s);
    onPushConsentLoaded?.call(settings['push_notifications_enabled'] == true);
    onProfileLoaded?.call(me!);
  }

  /// Gọi sau mỗi thay đổi giao dịch / chuyển tiền: số dư, tổng quan và ngân sách được cập nhật lại.
  Future<void> afterTxChange() async {
    txVersion++;
    await refreshSummary();
  }

  DateTime? _lastSummary;

  Future<void> refreshSummary({Duration? ifOlderThan}) async {
    final last = _lastSummary;
    if (ifOlderThan != null && last != null && DateTime.now().difference(last) < ifOlderThan) return;
    _lastSummary = DateTime.now();
    try {
      final r = await Future.wait([api.get('/wallets'), api.get('/reports/overview'), api.get('/budgets')]);
      _applyWallets(r[0]);
      _applyOverview(r[1]);
      budgets = (r[2]['items'] as List).map((e) => Budget.fromJson(Map<String, dynamic>.from(e))).toList();
      refreshVersion++;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> reloadWallets() async {
    final w = await api.get('/wallets');
    _applyWallets(w);
    notifyListeners();
  }

  Future<void> reloadCategories() async {
    final c = await api.get('/categories', query: {'include_hidden': 'true'});
    categories = (c['items'] as List).map((e) => TxCategory.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> reloadBudgets() async {
    final b = await api.get('/budgets');
    budgets = (b['items'] as List).map((e) => Budget.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> updateSettings(Map<String, dynamic> patch) async {
    settings = Map<String, dynamic>.from(await api.patch('/settings', patch));
    notifyListeners();
  }

  void setUnread(int n) {
    unreadAlerts = n;
    notifyListeners();
  }

  void clear() {
    me = null;
    wallets = [];
    currencyRates = {};
    totalBalance = 0;
    totalApprox = false;
    categories = [];
    overview = null;
    overviewMonthTxs = [];
    overviewRecentPool = [];
    budgets = [];
    settings = {};
    unreadAlerts = 0;
    hideAmounts = false;
    overviewWalletFilter = WalletTypeFilter.all;
    overviewPeriod = OverviewPeriod.month;
    notifyListeners();
  }

  // ---------------------------------------------------------------- giao dịch & chuyển tiền
  Future<(Tx, List<String>, int)> createTx(TxDraft d, {String source = 'manual', List<Uint8List> images = const []}) async {
    final r = await api.post('/transactions', {
      'idempotency_key': d.idempotencyKey,
      'type': d.type,
      'amount': d.amount,
      'category_id': d.categoryId,
      'wallet_id': d.walletId,
      'occurred_at': d.occurredAt.toUtc().toIso8601String(),
      if (d.note != null && d.note!.trim().isNotEmpty) 'note': d.note!.trim(),
      'source': source,
    });
    final tx = Tx.fromJson(Map<String, dynamic>.from(r));
    final failed = await uploadImages(tx.id, images);
    await afterTxChange();
    return (tx, ((r['warnings'] as List?) ?? []).cast<String>(), failed);
  }

  Future<(Tx, List<String>)> createTransfer({
    required String idempotencyKey,
    required String fromWalletId,
    required String toWalletId,
    required int amount,
    int? toAmount,
    required DateTime occurredAt,
    String? note,
  }) async {
    final r = await api.post('/transfers', {
      'idempotency_key': idempotencyKey,
      'from_wallet_id': fromWalletId,
      'to_wallet_id': toWalletId,
      'amount': amount,
      if (toAmount != null) 'to_amount': toAmount,
      'occurred_at': occurredAt.toUtc().toIso8601String(),
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
    final tx = Tx.fromJson(Map<String, dynamic>.from(r));
    await afterTxChange();
    return (tx, ((r['warnings'] as List?) ?? []).cast<String>());
  }

  Future<Tx> updateTransfer({
    required String id,
    required String fromWalletId,
    required String toWalletId,
    required int amount,
    int? toAmount,
    required DateTime occurredAt,
    String? note,
  }) async {
    final r = await api.patch('/transfers/$id', {
      'from_wallet_id': fromWalletId,
      'to_wallet_id': toWalletId,
      'amount': amount,
      if (toAmount != null) 'to_amount': toAmount,
      'occurred_at': occurredAt.toUtc().toIso8601String(),
      'note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    });
    final tx = Tx.fromJson(Map<String, dynamic>.from(r));
    await afterTxChange();
    return tx;
  }

  Future<void> deleteTransfer(String id) async {
    await api.delete('/transfers/$id');
    await afterTxChange();
  }

  Future<int> uploadImages(String txId, List<Uint8List> images) async {
    var failed = 0;
    for (final img in images) {
      try {
        await api.uploadBytes('/transactions/$txId/attachments', img);
      } on ApiException catch (e) {
        lastUploadError = e.message;
        if (e.code == 'offline' || e.status >= 500) {
          await _savePending(txId, img);
          failed++;
        } else {
          rethrow;
        }
      }
    }
    return failed;
  }

  Future<void> _savePending(String txId, Uint8List img) async {
    final key = 'pending:$txId:${const Uuid().v4()}';
    await cache.putBytes(key, img);
    final idx = ((await cache.getJson('pending_index')) as List?)?.cast<String>() ?? [];
    idx.add(key);
    await cache.putJson('pending_index', idx);
  }

  Future<List<String>> pendingKeys(String txId) async {
    final idx = ((await cache.getJson('pending_index')) as List?)?.cast<String>() ?? [];
    return idx.where((k) => k.startsWith('pending:$txId:')).toList();
  }

  Future<Uint8List?> pendingImage(String key) => cache.getBytes(key);

  Future<int> retryPending(String txId) async {
    final idx = ((await cache.getJson('pending_index')) as List?)?.cast<String>() ?? [];
    var left = 0;
    for (final key in idx.where((k) => k.startsWith('pending:$txId:')).toList()) {
      final img = await cache.getBytes(key);
      if (img == null) {
        idx.remove(key);
        continue;
      }
      try {
        await api.uploadBytes('/transactions/$txId/attachments', img);
        idx.remove(key);
        await cache.remove(key);
      } on ApiException catch (e) {
        lastUploadError = e.message;
        if (e.code == 'offline' || e.status >= 500) {
          left++;
        } else {
          idx.remove(key);
          await cache.remove(key);
        }
      }
    }
    await cache.putJson('pending_index', idx);
    return left;
  }
}

extension on TxDraft {
  String get idempotencyKey => key;
}
