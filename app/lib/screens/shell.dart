import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/share_inbox.dart';
import '../core/theme.dart';
import '../state/app_data.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'alerts_screen.dart';
import 'budget_screens.dart';
import 'overview_screen.dart';
import 'report_screen.dart';
import 'scan_screen.dart';
import 'transaction_screens.dart';
import 'tx_form_screen.dart';
import 'wallet_screens.dart';

const double kBottomNavHeight = 64.0;
const double kDetachedFabSize = 56.0;
const double kDetachedFabGap = 16.0;
/// Thanh điều hướng dạng nổi: cách mép dưới và hai bên màn hình.
const double kNavFloatGap = 10.0;

/// Padding đáy chuẩn cho các màn hình cuộn nằm dưới lớp phủ thanh điều hướng + FAB (Mục 7):
/// chiều cao thanh điều hướng nổi (kể cả safe-area và khoảng cách đáy) + 56dp (FAB, nếu có) + 24dp đệm.
double shellBottomPadding(BuildContext context, {bool hasFab = true}) {
  final navTotal = kBottomNavHeight + MediaQuery.paddingOf(context).bottom + kNavFloatGap;
  return navTotal + (hasFab ? kDetachedFabSize + 24.0 : 20.0);
}

/// Khung chính 5 tab chia đều: Trợ lý · Giao dịch · Ví · Ngân sách · Báo cáo (Mục 4–7).
/// Thanh điều hướng và FAB là lớp phủ (overlay) trượt ẩn khi cuộn xuống (>10dp) và hiện lại khi cuộn lên.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int _tab = 0;
  final Set<int> _visited = {0};
  bool _opening = false;
  bool _chromeVisible = true;
  double _scrollAccum = 0;
  late final Session _session;
  late final AnimationController _hideCtrl;
  late final Animation<double> _hideAnim;

  @override
  void initState() {
    super.initState();
    _hideCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
    _hideAnim = CurvedAnimation(parent: _hideCtrl, curve: Curves.easeInOut);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _session = context.read<Session>()..addListener(_checkLink);
    // UC21: ảnh chia sẻ từ app khác (Grab, Shopee, ngân hàng...) -> AI đọc ảnh.
    WidgetsBinding.instance.addPostFrameCallback((_) => ShareInbox.instance.attach(_onSharedImage));
  }

  /// Ảnh chia sẻ tới lúc đang khóa PIN: giữ lại, mở khóa xong mới mở màn đọc ảnh (không gửi ảnh đi khi chưa mở khóa).
  Uint8List? _sharedWaiting;

  void _onSharedImage(Uint8List image) {
    if (!mounted) return;
    if (_session.status != SessionStatus.ready) {
      _sharedWaiting = image;
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ScanImageScreen(image: image)));
  }

  @override
  void dispose() {
    ShareInbox.instance.detach(_onSharedImage);
    _hideCtrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_checkLink);
    super.dispose();
  }

  void _setChromeVisible(bool visible) {
    if (_chromeVisible == visible) return;
    setState(() => _chromeVisible = visible);
    if (visible) {
      _hideCtrl.reverse();
    } else {
      _hideCtrl.forward();
    }
  }

  bool _onScrollNotification(ScrollNotification n) {
    // Tab Trợ lý có ô nhập cố định phía trên thanh điều hướng: không ẩn thanh khi cuộn.
    if (_tab == 0) return false;
    // Chỉ theo dõi cuộn dọc của danh sách nội dung chính; bỏ qua cuộn ngang (hàng chip, ảnh).
    if (n.metrics.axis != Axis.vertical) return false;
    // Nội dung ngắn không cuộn được hoặc đã về sát đầu trang: luôn hiện lại.
    if (n.metrics.maxScrollExtent <= 0 || n.metrics.pixels <= 0) {
      _scrollAccum = 0;
      _setChromeVisible(true);
      return false;
    }
    // Bỏ qua hiệu ứng nảy (overscroll) ở đầu/cuối.
    if (n is OverscrollNotification ||
        n.metrics.outOfRange ||
        n.metrics.pixels < 0 ||
        n.metrics.pixels > n.metrics.maxScrollExtent) {
      return false;
    }
    if (n is ScrollUpdateNotification) {
      final delta = n.scrollDelta;
      if (delta == null || delta == 0) return false;
      if ((_scrollAccum > 0 && delta < 0) || (_scrollAccum < 0 && delta > 0)) {
        _scrollAccum = 0;
      }
      _scrollAccum += delta;
      if (_scrollAccum > 10.0 && n.metrics.pixels > 10.0) {
        _scrollAccum = 0;
        _setChromeVisible(false);
      } else if (_scrollAccum < -10.0) {
        _scrollAccum = 0;
        _setChromeVisible(true);
      }
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && context.read<Session>().status == SessionStatus.ready) {
      context.read<AppData>().refreshSummary(ifOlderThan: const Duration(seconds: 30));
    }
  }

  Future<void> _load() async {
    try {
      await context.read<AppData>().loadAll();
      if (!mounted) return;
      final s = context.read<Session>();
      if (s.rootedWarning) {
        s.rootedWarning = false;
        showDialog(
          context: context,
          builder: (c) => AlertDialog(
            icon: const Icon(Icons.warning_amber_rounded),
            title: const Text('Thiết bị có thể đã bị root/jailbreak'),
            content: const Text('Trên thiết bị này, dữ liệu tài chính của bạn có nguy cơ bị ứng dụng khác đọc trộm. '
                'Hãy cân nhắc trước khi sử dụng.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tôi hiểu'))],
          ),
        );
      }
      _checkLink();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _checkLink() {
    final waiting = _sharedWaiting;
    if (waiting != null && _session.status == SessionStatus.ready && mounted) {
      _sharedWaiting = null;
      _onSharedImage(waiting);
    }
    final s = context.read<Session>();
    final link = s.pendingLink;
    if (link == null || s.status != SessionStatus.ready || !mounted) return;
    s.pendingLink = null;
    final budgetId = link['budget_id'];
    if (budgetId is String) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => BudgetDetailScreen(budgetId: budgetId)));
    } else {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const AlertsScreen()));
    }
  }

  void _go(int i) {
    if (_tab == 1 && i != 1) txSelectionBridge.clearIfSelecting();
    _scrollAccum = 0;
    _setChromeVisible(true);
    setState(() {
      _tab = i;
      _visited.add(i);
    });
  }

  Future<void> _openAdd() async {
    if (_opening) return;
    _opening = true;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TxFormScreen()));
    _opening = false;
  }

  Widget _page(BuildContext context, int i) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    return switch (i) {
      0 => OverviewScreen(
          onOpenTab: _go,
          budgetTabIndex: 3,
          // Ô nhập của trợ lý nằm ngay trên thanh điều hướng nổi (tab này không có FAB).
          bottomPadding: kBottomNavHeight + MediaQuery.paddingOf(context).bottom + kNavFloatGap,
        ),
      1 => const TransactionsScreen(),
      2 => const WalletsScreen(),
      3 => const BudgetsScreen(),
      _ => ReportScreen(bottomPadding: shellBottomPadding(context, hasFab: true)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final navTotalHeight = kBottomNavHeight + safeBottom + kNavFloatGap;
    // Đang gõ phím (bàn phím mở): ẩn thanh điều hướng và FAB để ô nhập không bị đẩy lên quá cao.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    // Tab Trợ lý đã có ô nhập riêng, tab Ví ẩn FAB để tránh nhầm "thêm ví" với "thêm giao dịch".
    final showFab = _tab != 0 && _tab != 2 && !keyboard;
    final line = Theme.of(context).dividerTheme.color ?? context.cs.outlineVariant;

    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Đang chọn nhiều giao dịch: Back chỉ bỏ chọn, chưa rời tab.
        if (_tab == 1 && txSelectionBridge.clearIfSelecting()) return;
        if (_tab != 0) _go(0);
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: IndexedStack(
                  index: _tab,
                  children: [for (var i = 0; i < 5; i++) _page(context, i)],
                ),
              ),
            ),
            if (showFab)
              Positioned(
                right: 16,
                bottom: navTotalHeight + kDetachedFabGap,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: AnimatedBuilder(
                    animation: _hideAnim,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, (navTotalHeight + kDetachedFabGap + kDetachedFabSize + 12) * _hideAnim.value),
                      child: child,
                    ),
                    child: SizedBox(
                      width: kDetachedFabSize,
                      height: kDetachedFabSize,
                      child: FloatingActionButton(
                        key: const ValueKey('shell_add_tx_fab'),
                        tooltip: 'Thêm giao dịch',
                        shape: const CircleBorder(),
                        onPressed: _openAdd,
                        child: const Icon(Icons.add_rounded, size: 30),
                      ),
                    ),
                  ),
                ),
              ),
            if (!keyboard) Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_chromeVisible,
                child: AnimatedBuilder(
                  animation: _hideAnim,
                  builder: (context, child) => Transform.translate(
                    offset: Offset(0, (navTotalHeight + 8) * _hideAnim.value),
                    child: child,
                  ),
                  // Thanh nổi bo tròn kiểu bento: nền thẻ, bóng mờ nhẹ.
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(kNavFloatGap + 2, 0, kNavFloatGap + 2, safeBottom + kNavFloatGap),
                    child: Container(
                      key: const ValueKey('shell_bottom_nav'),
                      height: kBottomNavHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: context.cs.surface,
                        borderRadius: BorderRadius.circular(24),
                        border: context.isDark ? Border.all(color: line) : null,
                        boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 18, offset: Offset(0, 6))],
                      ),
                      child: Row(
                        children: [
                          _NavItem(icon: Icons.auto_awesome_rounded, label: 'Trợ lý', on: _tab == 0, onTap: () => _go(0)),
                          _NavItem(icon: Icons.receipt_long_rounded, label: 'Giao dịch', on: _tab == 1, onTap: () => _go(1)),
                          _NavItem(icon: Icons.account_balance_wallet_rounded, label: 'Ví', on: _tab == 2, onTap: () => _go(2)),
                          _NavItem(icon: Icons.track_changes_rounded, label: 'Ngân sách', on: _tab == 3, onTap: () => _go(3)),
                          _NavItem(icon: Icons.pie_chart_rounded, label: 'Báo cáo', on: _tab == 4, onTap: () => _go(4)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;
  const _NavItem({required this.icon, required this.label, required this.on, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final color = on ? context.cs.primary : context.muted;
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: kBottomNavHeight,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Mục đang chọn: biểu tượng nằm trong "viên thuốc" màu nhấn.
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  width: on ? 52 : 32,
                  height: 28,
                  decoration: BoxDecoration(
                    color: on ? context.cs.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, size: 22, color: on ? context.cs.onPrimary : color),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: color,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
