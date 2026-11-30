import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/currencies.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_data.dart';
import '../widgets/common.dart';
import '../widgets/tx_editor.dart';
import 'shell.dart';
import 'transaction_screens.dart';

/// Callback điều hướng sang form chuyển tiền (được nối đầy đủ ở mục 11).
void Function(BuildContext context)? transferOpenerOverride;

/// Mở chức năng chuyển tiền giữa các ví; nếu chưa đủ 2 ví đang dùng thì hiện hộp thoại kèm nút "Thêm ví".
Future<void> openTransferFromWallets(BuildContext context) async {
  final d = context.read<AppData>();
  if (d.activeWallets.length < 2) {
    final add = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Chưa đủ ví'),
        content: const Text('Cần ít nhất 2 ví để chuyển tiền'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Đóng')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Thêm ví')),
        ],
      ),
    );
    if (add == true && context.mounted) {
      await openWalletForm(context);
    }
    return;
  }
  if (transferOpenerOverride != null) {
    transferOpenerOverride!(context);
  }
}

/// Mục 4 & UC04 Quản lý ví: dùng chung cho cả tab Ví ở thanh điều hướng dưới và mục Ví trong Cài đặt.
class WalletsScreen extends StatelessWidget {
  final bool standalone;
  const WalletsScreen({super.key, this.standalone = false});

  @override
  Widget build(BuildContext context) {
    final d = context.watch<AppData>();
    final active = d.wallets.where((w) => !w.isArchived).toList();
    final archived = d.wallets.where((w) => w.isArchived).toList();
    final bottomPad = standalone ? 32.0 : shellBottomPadding(context, hasFab: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ví'),
        actions: [
          IconButton(
            tooltip: 'Chuyển tiền',
            icon: const Icon(Icons.swap_horiz_rounded),
            onPressed: () => openTransferFromWallets(context),
          ),
          IconButton(
            tooltip: 'Thêm ví',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => openWalletForm(context),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: d.reloadWallets,
        child: d.wallets.isEmpty
            ? ListView(
                padding: EdgeInsets.fromLTRB(16, 24, 16, bottomPad),
                children: [
                  EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'Chưa có ví nào',
                    action: FilledButton.icon(
                      onPressed: () => openWalletForm(context),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Thêm ví đầu tiên'),
                    ),
                  ),
                ],
              )
            : ListView(
                padding: EdgeInsets.fromLTRB(16, 4, 16, bottomPad),
                children: [
                  Card(
                    child: ListTile(
                      title: const Text('Tổng tài sản tính vào tổng'),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Money(
                          d.totalBalance,
                          approx: d.totalApprox,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                    ),
                  ),
                  if (active.isNotEmpty) ...[
                    const SectionTitle('Đang dùng'),
                    Card(child: Column(children: [for (final w in active) _WalletTile(w: w)])),
                  ],
                  if (archived.isNotEmpty) ...[
                    const SectionTitle('Đã lưu trữ'),
                    Card(child: Column(children: [for (final w in archived) _WalletTile(w: w)])),
                  ],
                  const SizedBox(height: 14),
                  _DashedAddWalletCard(onTap: () => openWalletForm(context)),
                ],
              ),
      ),
    );
  }
}

Future<void> openWalletForm(BuildContext context, {Wallet? edit, String? initialType}) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _WalletForm(edit: edit, initialType: initialType),
    );

class _DashedAddWalletCard extends StatelessWidget {
  final VoidCallback onTap;
  const _DashedAddWalletCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final borderColor = context.cs.primary.withValues(alpha: 0.55);
    return Semantics(
      button: true,
      label: 'Thêm ví',
      child: CustomPaint(
        painter: _DashedRRectPainter(color: borderColor, radius: 18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, color: context.cs.primary),
                  const SizedBox(width: 6),
                  Text(
                    '+ Thêm ví',
                    style: TextStyle(color: context.cs.primary, fontWeight: FontWeight.w600),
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

class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedRRectPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    const dash = 6.0;
    const gap = 5.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final end = (dist + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(dist, end), paint);
        dist += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter old) => old.color != color || old.radius != radius;
}

class _WalletTile extends StatelessWidget {
  final Wallet w;
  const _WalletTile({required this.w});

  Future<void> _action(BuildContext context, String a) async {
    final api = context.read<ApiClient>();
    final data = context.read<AppData>();
    try {
      switch (a) {
        case 'edit':
          await openWalletForm(context, edit: w);
        case 'archive':
          await api.post('/wallets/${w.id}/archive');
        case 'unarchive':
          await api.post('/wallets/${w.id}/unarchive');
        case 'adjust':
          final v = await showDialog<int>(context: context, builder: (_) => _AdjustDialog(w: w));
          if (v != null) {
            if (v.abs() > maxMoney) {
              if (context.mounted) showInfo(context, 'Số dư thực tế vượt giới hạn cho phép');
              return;
            }
            await api.post('/wallets/${w.id}/adjust', {'balance': v});
            await data.afterTxChange();
          }
        case 'delete':
          if (!await confirm(context, 'Xóa ví ${w.name}?', 'Chỉ xóa được ví chưa có giao dịch.', ok: 'Xóa', danger: true)) return;
          await api.delete('/wallets/${w.id}');
        case 'history':
          await Navigator.push(context, MaterialPageRoute(builder: (_) => _WalletHistory(w: w)));
      }
      await data.reloadWallets();
      await data.refreshSummary();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasNote = w.note.trim().isNotEmpty;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: context.cs.primary.withValues(alpha: 0.12),
        child: Icon(walletIcon(w.type), color: context.cs.primary),
      ),
      title: Text(w.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasNote)
            Text(
              w.note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.muted, fontSize: 12.5),
            )
          else
            Text(
              w.currency == 'VND' ? w.typeLabel : '${w.typeLabel} · ${w.currency}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.muted, fontSize: 12.5),
            ),
          if (!w.includeInTotal)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: context.cs.onSurfaceVariant.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Không tính vào tổng',
                  style: TextStyle(fontSize: 11, color: context.muted, fontWeight: FontWeight.w500),
                ),
              ),
            ),
        ],
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.34),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Money(
              w.balance,
              currency: w.currency,
              style: TextStyle(fontWeight: FontWeight.w700, color: w.balance < 0 ? context.expenseColor : null),
            ),
          ),
        ),
        PopupMenuButton<String>(
          onSelected: (a) => _action(context, a),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'history', child: Text('Xem giao dịch')),
            const PopupMenuItem(value: 'edit', child: Text('Sửa ví')),
            const PopupMenuItem(value: 'adjust', child: Text('Điều chỉnh số dư')),
            PopupMenuItem(value: w.isArchived ? 'unarchive' : 'archive', child: Text(w.isArchived ? 'Dùng lại' : 'Lưu trữ')),
            if (!w.hasAnyTx && w.txCount == 0) const PopupMenuItem(value: 'delete', child: Text('Xóa ví')),
          ],
        ),
      ]),
      onTap: () => _action(context, 'history'),
    );
  }
}

class _AdjustDialog extends StatefulWidget {
  final Wallet w;
  const _AdjustDialog({required this.w});
  @override
  State<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends State<_AdjustDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hide = context.select<AppData, bool>((d) => d.hideAmounts);
    final curText = hide ? hiddenMoney : formatCurrency(widget.w.balance, currency: widget.w.currency);
    return AlertDialog(
      title: const Text('Điều chỉnh số dư'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Số dư hiện tại: $curText. Nhập số dư thực tế, app sẽ tạo một giao dịch điều chỉnh.'),
        const SizedBox(height: 12),
        TextField(
          controller: _ctl,
          autofocus: true,
          keyboardType: currencyDecimals(widget.w.currency) > 0
              ? const TextInputType.numberWithOptions(decimal: true)
              : moneyKeyboard,
          textInputAction: TextInputAction.done,
          inputFormatters: [CurrencyInputFormatter(widget.w.currency)],
          decoration: InputDecoration(labelText: 'Số dư thực tế', suffixText: currencySymbol(widget.w.currency)),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Hủy')),
        FilledButton(
          onPressed: () => Navigator.pop(context, parseCurrencyInput(_ctl.text, widget.w.currency)),
          child: const Text('Điều chỉnh'),
        ),
      ],
    );
  }
}

class _WalletHistory extends StatelessWidget {
  final Wallet w;
  const _WalletHistory({required this.w});
  @override
  Widget build(BuildContext context) =>
      TransactionsScreen(initialWalletId: w.id, title: w.name, standalone: true, fixedWallet: true);
}

class _WalletForm extends StatefulWidget {
  final Wallet? edit;
  final String? initialType;
  const _WalletForm({this.edit, this.initialType});
  @override
  State<_WalletForm> createState() => _WalletFormState();
}

class _WalletFormState extends State<_WalletForm> {
  late final _name = TextEditingController(text: widget.edit?.name ?? '');
  final _initial = TextEditingController();
  late String _type = widget.edit?.type ?? widget.initialType ?? 'bank';

  @override
  void dispose() {
    _name.dispose();
    _initial.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return showInfo(context, 'Nhập tên ví');
    final initial = parseMoney(_initial.text) ?? 0;
    if (widget.edit == null && initial > maxMoney) return showInfo(context, 'Số dư ban đầu tối đa 10 tỷ đồng');
    final api = context.read<ApiClient>();
    final data = context.read<AppData>();
    try {
      if (widget.edit == null) {
        await api.post('/wallets', {
          'name': _name.text.trim(),
          'type': _type,
          'initial_balance': initial,
        });
      } else {
        await api.patch('/wallets/${widget.edit!.id}', {'name': _name.text.trim(), 'type': _type});
      }
      await data.reloadWallets();
      await data.afterTxChange();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.edit == null ? 'Thêm ví' : 'Sửa ví', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextField(
              controller: _name,
              inputFormatters: const [MaxLengthFormatter(50)],
              buildCounter: lengthCounter(_name, 50),
              decoration: const InputDecoration(labelText: 'Tên ví', hintText: 'vd: MoMo, Vietcombank')),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'cash', label: Text('Tiền mặt'), icon: Icon(Icons.payments_outlined)),
              ButtonSegment(value: 'bank', label: Text('Ngân hàng'), icon: Icon(Icons.account_balance_outlined)),
              ButtonSegment(value: 'ewallet', label: Text('Ví điện tử'), icon: Icon(Icons.phone_iphone)),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          if (widget.edit == null) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _initial,
              keyboardType: moneyKeyboard,
              textInputAction: TextInputAction.done,
              inputFormatters: [MoneyInputFormatter()],
              decoration: const InputDecoration(labelText: 'Số dư ban đầu', suffixText: 'đ', helperText: 'Ghi thành giao dịch "Số dư ban đầu"'),
            ),
          ],
          const SizedBox(height: 20),
          BusyButton(label: 'Lưu', onPressed: _save),
        ]),
      );
}
