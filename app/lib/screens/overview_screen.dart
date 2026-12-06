import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_data.dart';
import '../state/overview_calculator.dart';
import '../widgets/common.dart';
import '../widgets/top_actions.dart';
import '../widgets/tx_tile.dart';
import 'ai_input_screen.dart';
import 'budget_screens.dart';
import 'camera_screen.dart';
import 'legal_screens.dart';
import 'report_screen.dart';
import 'transaction_screens.dart';
import 'tx_form_screen.dart';
import 'wallet_screens.dart';

/// 7.1 Màn hình tổng quan:
/// Header lời chào theo giờ → Hàng chip loại ví → Thẻ số dư xanh (số dư, công tắc Ngày | Tháng,
/// Thu/Chi, Chênh lệch) → Gõ nhanh → Ngân sách → Báo cáo → Giao dịch gần đây.
class OverviewScreen extends StatefulWidget {
  final ValueChanged<int> onOpenTab;
  final int budgetTabIndex;
  final DateTime? nowOverride;
  final double? bottomPadding;
  /// Callback mở form sửa chuyển tiền (được nối ở mục 11; mặc định mở chi tiết giao dịch).
  final void Function(BuildContext context, Tx transfer)? onTapTransfer;

  const OverviewScreen({
    super.key,
    required this.onOpenTab,
    this.budgetTabIndex = 2,
    this.nowOverride,
    this.bottomPadding,
    this.onTapTransfer,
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

  @override
  Widget build(BuildContext context) {
    final d = context.watch<AppData>();
    final o = d.overview;
    final effectiveNow = widget.nowOverride ?? _now;
    final greeting = buildGreeting(effectiveNow, d.me?['full_name'] as String?);
    final snap = o == null ? null : d.computeOverview(effectiveNow);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    greeting.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                      color: context.muted,
                    ),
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
            const SizedBox(height: 2),
            Text(
              'Tổng quan',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    color: context.cs.onSurface,
                    height: 1.15,
                  ),
            ),
          ],
        ),
        actions: topActions(context),
      ),
      body: RefreshIndicator(
        onRefresh: () => d.loadAll().catchError((e) {
          if (context.mounted) showError(context, e);
        }),
        child: o == null || snap == null
            ? ListView(children: [
                if (d.loading)
                  const Padding(padding: EdgeInsets.all(80), child: Center(child: CircularProgressIndicator()))
                else
                  EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'Chưa tải được dữ liệu',
                    subtitle: 'Kéo xuống để thử lại',
                    action: OutlinedButton(
                        onPressed: () => d.loadAll().catchError((e) {
                              if (context.mounted) showError(context, e);
                            }),
                        child: const Text('Thử lại')),
                  ),
              ])
            : ListView(
                padding: EdgeInsets.fromLTRB(16, 4, 16, widget.bottomPadding ?? 100),
                children: [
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
                  _WalletFilterBar(
                    selected: d.overviewWalletFilter,
                    onChanged: d.setOverviewWalletFilter,
                  ),
                  const SizedBox(height: 10),
                  _SummaryCard(
                    snap: snap,
                    onPeriodChanged: d.setOverviewPeriod,
                  ),
                  if (!snap.hasMatchingWallet)
                    _EmptyWalletHint(
                      filter: snap.walletFilter,
                      onAdd: () => openWalletForm(context, initialType: snap.walletFilter.walletTypeCode),
                    ),
                  const SizedBox(height: 14),
                  const _QuickInput(),
                  SectionTitle(
                    'Ngân sách',
                    trailing: TextButton(
                      onPressed: () => widget.onOpenTab(widget.budgetTabIndex),
                      child: const Text('Tất cả'),
                    ),
                  ),
                  _MainBudget(
                    o['main_budget'] == null ? null : Budget.fromJson(Map<String, dynamic>.from(o['main_budget'])),
                  ),
                  SectionTitle(
                    snap.reportTitle,
                    trailing: TextButton(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ReportScreen(
                            initialPeriod: snap.period.reportPeriodCode,
                            initialWalletType: snap.walletFilter.walletTypeCode,
                          ),
                        ),
                      ),
                      child: const Text('Chi tiết'),
                    ),
                  ),
                  _OverviewReportCard(report: snap.report),
                  SectionTitle(
                    'Giao dịch gần đây',
                    trailing: TextButton(
                      onPressed: () => widget.onOpenTab(1),
                      child: const Text('Xem tất cả'),
                    ),
                  ),
                  _Recent(
                    items: snap.recentTransactions,
                    onTapTransfer: widget.onTapTransfer,
                  ),
                ],
              ),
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
    final unselectedFg = context.isDark ? AppColors.accentDark : AppColors.accent;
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
            side: BorderSide(
              color: isSelected ? AppColors.accent : unselectedFg,
              width: 1,
            ),
            selectedColor: AppColors.accent,
            backgroundColor: Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            labelPadding: const EdgeInsets.only(left: 2, right: 6),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            avatar: Icon(
              _iconOf(f),
              size: 18,
              color: isSelected ? Colors.white : unselectedFg,
            ),
            label: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: Theme.of(context).textTheme.labelLarge!.copyWith(
                    color: isSelected ? Colors.white : unselectedFg,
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

/// Mục 3: Thẻ số dư xanh gồm: nhãn + số dư → công tắc Ngày | Tháng → Thu/Chi → Chênh lệch.
class _SummaryCard extends StatelessWidget {
  final OverviewSnapshot snap;
  final ValueChanged<OverviewPeriod> onPeriodChanged;
  const _SummaryCard({required this.snap, required this.onPeriodChanged});

  @override
  Widget build(BuildContext context) {
    const onP = Colors.white;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: [AppColors.accent, Color.lerp(AppColors.accent, Colors.black, 0.25)!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, if (cur != null) cur]),
            child: Text(
              snap.balanceLabel,
              key: ValueKey(snap.balanceLabel),
              style: TextStyle(color: onP.withValues(alpha: 0.82)),
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Money(
                snap.totalBalance,
                key: ValueKey('bal_${snap.walletFilter.name}_${snap.totalBalance}_${snap.balanceApprox}'),
                approx: snap.balanceApprox,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: onP),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _PeriodSwitch(
            selected: snap.period,
            onChanged: onPeriodChanged,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: snap.incomeLabel,
                  value: snap.income,
                  approx: snap.incomeApprox,
                  icon: Icons.south_west_rounded,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Stat(
                  label: snap.expenseLabel,
                  value: snap.expense,
                  approx: snap.expenseApprox,
                  icon: Icons.north_east_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('Chênh lệch: ', style: TextStyle(color: onP.withValues(alpha: 0.82))),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Money(
                      snap.net,
                      key: ValueKey('net_${snap.walletFilter.name}_${snap.period.name}_${snap.net}_${snap.netApprox}'),
                      sign: true,
                      approx: snap.netApprox,
                      style: const TextStyle(color: onP, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Công tắc 2 nút viên thuốc "Ngày | Tháng": mục chọn nền mint + chữ xanh đậm, mục chưa chọn nền trắng mờ 15% + chữ trắng.
class _PeriodSwitch extends StatelessWidget {
  final OverviewPeriod selected;
  final ValueChanged<OverviewPeriod> onChanged;
  const _PeriodSwitch({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final mintBg = context.isDark ? AppColors.accentDark : context.cs.primaryContainer;
    final mintFg = context.isDark ? AppColors.ink : context.cs.onPrimaryContainer;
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
          constraints: const BoxConstraints(minHeight: 48, minWidth: 76),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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

class _Stat extends StatelessWidget {
  final String label;
  final int value;
  final bool approx;
  final IconData icon;
  const _Stat({required this.label, required this.value, required this.approx, required this.icon});

  @override
  Widget build(BuildContext context) {
    const onP = Colors.white;
    return Row(
      children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: onP.withValues(alpha: 0.15),
          child: Icon(icon, size: 16, color: onP),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, if (cur != null) cur]),
                child: Text(
                  label,
                  key: ValueKey(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: onP.withValues(alpha: 0.82), fontSize: 12),
                ),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Money(
                    value,
                    key: ValueKey('${label}_${value}_$approx'),
                    approx: approx,
                    style: const TextStyle(color: onP, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Khối báo cáo danh mục trên màn Tổng quan, nhận dữ liệu trực tiếp từ [OverviewCalculator].
class _OverviewReportCard extends StatelessWidget {
  final CategoryReportData report;
  const _OverviewReportCard({required this.report});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: report.isEmpty ? _buildEmpty(context) : _buildChart(context),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final ringColor = context.cs.outlineVariant.withValues(alpha: 0.55);
    return Padding(
      key: const ValueKey('empty_report'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            height: 96,
            child: PieChart(
              PieChartData(
                sectionsSpace: 0,
                centerSpaceRadius: 30,
                sections: [
                  PieChartSectionData(
                    value: 1,
                    color: ringColor,
                    radius: 16,
                    showTitle: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Text(
              'Chưa có chi tiêu',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(color: context.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChart(BuildContext context) {
    final slices = report.slices;
    final shown = slices.take(4).toList();
    final otherCount = report.otherCategories.length;
    final hiddenCount = slices.skip(shown.length).fold<int>(
          0,
          (n, s) => n + (s.categoryId == null ? otherCount : 1),
        );

    return Row(
      key: ValueKey('chart_${report.total}_${slices.length}_${report.approx}'),
      children: [
        SizedBox(
          width: 120,
          height: 120,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: 36,
                  sections: [
                    for (final s in slices)
                      PieChartSectionData(
                        value: s.amount.toDouble(),
                        color: s.categoryId == null ? Colors.grey : hexColor(s.color),
                        radius: 20,
                        showTitle: false,
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Tổng chi', style: TextStyle(fontSize: 11, color: context.muted)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Money(
                        report.total,
                        short: true,
                        approx: report.approx,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in shown)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: s.categoryId == null ? Colors.grey : hexColor(s.color),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text('${s.percent.toStringAsFixed(0)}%', style: TextStyle(color: context.muted)),
                    ],
                  ),
                ),
              if (hiddenCount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 18),
                  child: Text('+$hiddenCount danh mục khác', style: TextStyle(color: context.muted, fontSize: 12.5)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Ô nhập nhanh bằng câu tự nhiên + nút camera "chụp trước, nhập sau".
class _QuickInput extends StatelessWidget {
  const _QuickInput();
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(children: [
            const SizedBox(width: 6),
            Icon(Icons.auto_awesome_rounded, color: context.cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  if (!await ensureThirdPartyAiConsent(context) || !context.mounted) return;
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const AiInputScreen()));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                  child: Text('Gõ nhanh: "trưa nay ăn phở 50k"', style: TextStyle(color: context.muted)),
                ),
              ),
            ),
            IconButton.filledTonal(
              key: const ValueKey('overview_voice_btn'),
              tooltip: 'Nói để nhập',
              icon: const Icon(Icons.mic_rounded),
              onPressed: () async {
                if (!await ensureThirdPartyAiConsent(context) || !context.mounted) return;
                Navigator.push(context, MaterialPageRoute(builder: (_) => const AiInputScreen(startVoice: true)));
              },
            ),
            const SizedBox(width: 4),
            IconButton.filledTonal(
              tooltip: 'Chụp ảnh rồi nhập',
              icon: const Icon(Icons.photo_camera_rounded),
              onPressed: () async {
                if (!await ensureThirdPartyAiConsent(context) || !context.mounted) return;
                Navigator.push(
                  context,
                  MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CameraScreen(quickInput: true)),
                );
              },
            ),
          ]),
        ),
      );
}

class _MainBudget extends StatelessWidget {
  final Budget? b;
  const _MainBudget(this.b);
  @override
  Widget build(BuildContext context) {
    if (b == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.track_changes_rounded),
          title: const Text('Chưa có ngân sách'),
          subtitle: const Text('Đặt hạn mức để app nhắc bạn trước khi chi quá tay'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BudgetFormScreen())),
        ),
      );
    }
    return BudgetCard(b: b!);
  }
}

class _Recent extends StatelessWidget {
  final List<Tx> items;
  final void Function(BuildContext context, Tx transfer)? onTapTransfer;
  const _Recent({required this.items, this.onTapTransfer});

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const Card(
        child: EmptyState(
          icon: Icons.receipt_long_rounded,
          title: 'Chưa có giao dịch',
          subtitle: 'Bấm nút + để ghi khoản đầu tiên',
        ),
      );
    }
    return Card(
      child: Column(children: [
        for (final t in items)
          TxTile(
            tx: t,
            showDate: true,
            onTap: () {
              if (t.isTransfer) {
                if (onTapTransfer != null) {
                  onTapTransfer!(context, t);
                } else {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => TxFormScreen(edit: t)));
                }
              } else {
                Navigator.push(context, MaterialPageRoute(builder: (_) => TxDetailScreen(id: t.id)));
              }
            },
          ),
      ]),
    );
  }
}
