import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_data.dart';
import '../state/overview_calculator.dart';
import '../widgets/common.dart';
import '../widgets/top_actions.dart';
import 'assistant.dart';
import 'budget_screens.dart';
import 'wallet_screens.dart';

/// Màn chính "Trợ lý" (thay cho Tổng quan cũ, giao diện bento):
/// lời chào → hàng chip loại ví → các ô số liệu (số dư + Ngày | Tháng + chênh lệch, thu, chi, ngân sách chính)
/// → khung trợ lý (tóm tắt hôm nay, gợi ý AI, trò chuyện) và ô nhập chung ở đáy (gõ, nói, quét ảnh).
/// Báo cáo danh mục chuyển sang tab Báo cáo; giao dịch gần đây xem ở tab Giao dịch.
class OverviewScreen extends StatefulWidget {
  final ValueChanged<int> onOpenTab;
  final int budgetTabIndex;
  final DateTime? nowOverride;
  /// Khoảng chừa cho thanh điều hướng nổi ở đáy.
  final double? bottomPadding;

  const OverviewScreen({
    super.key,
    required this.onOpenTab,
    this.budgetTabIndex = 3,
    this.nowOverride,
    this.bottomPadding,
  });

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> with WidgetsBindingObserver {
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Tự cập nhật lời chào theo giờ thiết bị khi ứng dụng quay lại từ nền.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() => _now = DateTime.now());
    }
  }

  Future<void> _reload(AppData d) => d.loadAll().catchError((e) {
        if (mounted) showError(context, e);
      });

  @override
  Widget build(BuildContext context) {
    final d = context.watch<AppData>();
    final o = d.overview;
    final effectiveNow = widget.nowOverride ?? _now;
    final greeting = buildGreeting(effectiveNow, d.me?['full_name'] as String?);
    final snap = o == null ? null : d.computeOverview(effectiveNow);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 16,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(greeting.text, maxLines: 1, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18)),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              greeting.isNight ? Icons.nightlight_round : Icons.wb_sunny_rounded,
              size: 19,
              color: greeting.isNight ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B),
            ),
          ],
        ),
        actions: topActions(context),
      ),
      body: o == null || snap == null
          ? RefreshIndicator(
              onRefresh: () => _reload(d),
              child: ListView(children: [
                if (d.loading)
                  const Padding(padding: EdgeInsets.all(80), child: Center(child: CircularProgressIndicator()))
                else
                  EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'Chưa tải được dữ liệu',
                    subtitle: 'Kéo xuống để thử lại',
                    action: OutlinedButton(onPressed: () => _reload(d), child: const Text('Thử lại')),
                  ),
              ]),
            )
          : AssistantPanel(
              navInset: widget.bottomPadding ?? 0,
              nowOverride: widget.nowOverride,
              onRefresh: () => _reload(d),
              header: [
                if (d.offline)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: context.warnColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(children: [
                      Icon(Icons.wifi_off_rounded, size: 18),
                      SizedBox(width: 8),
                      Expanded(child: Text('Đang ngoại tuyến, hiển thị dữ liệu đã lưu.')),
                    ]),
                  ),
                _WalletFilterBar(selected: d.overviewWalletFilter, onChanged: d.setOverviewWalletFilter),
                const SizedBox(height: 8),
                _BentoHeader(snap: snap, onPeriodChanged: d.setOverviewPeriod),
                if (!snap.hasMatchingWallet)
                  _EmptyWalletHint(
                    filter: snap.walletFilter,
                    onAdd: () => openWalletForm(context, initialType: snap.walletFilter.walletTypeCode),
                  ),
                const SizedBox(height: 8),
                _BudgetTile(
                  budget: o['main_budget'] == null ? null : Budget.fromJson(Map<String, dynamic>.from(o['main_budget'])),
                  onOpen: () => widget.onOpenTab(widget.budgetTabIndex),
                ),
              ],
            ),
    );
  }
}

/// Mục 2: Hàng 3 chip chọn đơn ("Tất cả" | "Tiền mặt" | "Ngân hàng") đặt ngay trên thẻ số dư.
class _WalletFilterBar extends StatelessWidget {
  final WalletTypeFilter selected;
  final ValueChanged<WalletTypeFilter> onChanged;
  const _WalletFilterBar({required this.selected, required this.onChanged});

  static IconData _iconOf(WalletTypeFilter f) => switch (f) {
        WalletTypeFilter.all => Icons.format_list_bulleted_rounded,
        WalletTypeFilter.cash => Icons.payments_rounded,
        WalletTypeFilter.bank => Icons.account_balance_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final unselectedFg = context.cs.onSurface;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (var i = 0; i < WalletTypeFilter.values.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _buildChip(context, WalletTypeFilter.values[i], unselectedFg),
          ],
        ],
      ),
    );
  }

  Widget _buildChip(BuildContext context, WalletTypeFilter f, Color unselectedFg) {
    final isSelected = selected == f;
    return Semantics(
      excludeSemantics: true,
      button: true,
      selected: isSelected,
      label: 'Lọc theo ví: ${f.chipLabel}, ${isSelected ? 'đang chọn' : 'chưa chọn'}',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          child: ChoiceChip(
            showCheckmark: false,
            selected: isSelected,
            onSelected: (_) => onChanged(f),
            shape: const StadiumBorder(),
            side: BorderSide.none,
            selectedColor: context.cs.onSurface,
            backgroundColor: context.cs.surface,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            labelPadding: const EdgeInsets.only(left: 2, right: 6),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            avatar: Icon(
              _iconOf(f),
              size: 18,
              color: isSelected ? context.cs.surface : unselectedFg,
            ),
            label: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: Theme.of(context).textTheme.labelLarge!.copyWith(
                    color: isSelected ? context.cs.surface : unselectedFg,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
              child: Text(f.chipLabel, maxLines: 1, softWrap: false),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyWalletHint extends StatelessWidget {
  final WalletTypeFilter filter;
  final VoidCallback onAdd;
  const _EmptyWalletHint({required this.filter, required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Semantics(
        button: true,
        label: filter.emptyWalletHint,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onAdd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: context.cs.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      filter.emptyWalletHint,
                      style: TextStyle(
                        fontSize: 13,
                        color: context.cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Các ô số liệu kiểu bento: ô số dư màu nhấn (kèm Ngày | Tháng và chênh lệch) bên trái, ô thu và ô chi bên phải.
class _BentoHeader extends StatelessWidget {
  final OverviewSnapshot snap;
  final ValueChanged<OverviewPeriod> onPeriodChanged;
  const _BentoHeader({required this.snap, required this.onPeriodChanged});

  @override
  Widget build(BuildContext context) {
    const onP = Colors.white;
    final accent = context.isDark ? const Color(0xFF3657E0) : AppColors.accent;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          flex: 14,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(22)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, if (cur != null) cur]),
                child: Text(snap.balanceLabel, key: ValueKey(snap.balanceLabel), style: TextStyle(color: onP.withValues(alpha: 0.85), fontSize: 13)),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Money(
                    snap.totalBalance,
                    key: ValueKey('bal_${snap.walletFilter.name}_${snap.totalBalance}_${snap.balanceApprox}'),
                    approx: snap.balanceApprox,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: onP, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              _PeriodSwitch(selected: snap.period, onChanged: onPeriodChanged),
              const Spacer(),
              Row(children: [
                Text('Chênh lệch: ', style: TextStyle(color: onP.withValues(alpha: 0.85), fontSize: 12.5)),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Money(
                      snap.net,
                      key: ValueKey('net_${snap.walletFilter.name}_${snap.period.name}_${snap.net}_${snap.netApprox}'),
                      sign: true,
                      approx: snap.netApprox,
                      style: const TextStyle(color: onP, fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ),
              ]),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 10,
          child: Column(children: [
            Expanded(
              child: _StatTile(
                label: snap.incomeLabel,
                value: snap.income,
                approx: snap.incomeApprox,
                icon: Icons.south_west_rounded,
                bg: context.incomeTile,
                fg: context.incomeColor,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _StatTile(
                label: snap.expenseLabel,
                value: snap.expense,
                approx: snap.expenseApprox,
                icon: Icons.north_east_rounded,
                bg: context.expenseTile,
                fg: context.expenseColor,
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _PeriodSwitch extends StatelessWidget {
  final OverviewPeriod selected;
  final ValueChanged<OverviewPeriod> onChanged;
  const _PeriodSwitch({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    const mintBg = Colors.white;
    final mintFg = context.isDark ? const Color(0xFF1B2A8F) : AppColors.accent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < OverviewPeriod.values.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          _buildPill(OverviewPeriod.values[i], mintBg, mintFg),
        ],
      ],
    );
  }

  Widget _buildPill(OverviewPeriod p, Color mintBg, Color mintFg) {
    final isSelected = selected == p;
    return Semantics(
      excludeSemantics: true,
      button: true,
      selected: isSelected,
      label: 'Kỳ xem: ${p.segmentLabel}, ${isSelected ? 'đang chọn' : 'chưa chọn'}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(p),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 64),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected ? mintBg : Colors.white.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                p.segmentLabel,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? mintFg : Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final int value;
  final bool approx;
  final IconData icon;
  final Color bg, fg;
  const _StatTile({required this.label, required this.value, required this.approx, required this.icon, required this.bg, required this.fg});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Row(children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 4),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, if (cur != null) cur]),
                child: Text(label, key: ValueKey(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 12)),
              ),
            ),
          ]),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Money(value, key: ValueKey('${label}_${value}_$approx'), approx: approx, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 16)),
          ),
        ]),
      );
}

/// Ô ngân sách chính: thanh tiến độ và phần trăm; chưa có ngân sách thì mời đặt.
class _BudgetTile extends StatelessWidget {
  final Budget? budget;
  final VoidCallback onOpen;
  const _BudgetTile({required this.budget, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final b = budget;
    if (b == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.track_changes_rounded),
          title: const Text('Chưa có ngân sách'),
          subtitle: const Text('Đặt hạn mức để trợ lý nhắc bạn mỗi ngày nên tiêu bao nhiêu'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BudgetFormScreen())),
        ),
      );
    }
    final color = switch (b.status) { 'red' => context.expenseColor, 'yellow' => context.warnColor, _ => context.cs.primary };
    return Card(
      child: InkWell(
        key: const ValueKey('overview_budget_tile'),
        borderRadius: BorderRadius.circular(20),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (b.percent / 100).clamp(0, 1).toDouble(),
                    minHeight: 7,
                    color: color,
                    backgroundColor: context.cs.onSurface.withValues(alpha: 0.08),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            Text('${b.percent.round()}%', style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}
