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
import 'tx_form_screen.dart';

/// Mở màn hình chuyển tiền giữa các ví; nếu chưa đủ 2 ví đang dùng thì hiện hộp thoại kèm nút "Thêm ví".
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
  await Navigator.push(context, MaterialPageRoute(builder: (_) => const TxFormScreen(initialMode: 'transfer')));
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
          keyboardType: moneyKeyboardFor(widget.w.currency),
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

/// Mục 10: Form ví dùng chung cho tab Ví và Cài đặt.
/// Thứ tự trường: Tên ví → Loại ví → Đơn vị tiền tệ → Tỷ giá (khi ngoại tệ) → Số dư ban đầu (khi thêm mới)
/// → Ghi chú → công tắc "Tính vào tổng tài sản" → Lưu.
class _WalletForm extends StatefulWidget {
  final Wallet? edit;
  final String? initialType;
  const _WalletForm({this.edit, this.initialType});
  @override
  State<_WalletForm> createState() => _WalletFormState();
}

class _WalletFormState extends State<_WalletForm> {
  late final TextEditingController _name;
  late final TextEditingController _initial;
  late final TextEditingController _rate;
  late final TextEditingController _note;
  late String _type;
  late String _currency;
  late bool _includeInTotal;

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    final data = context.read<AppData>();
    _name = TextEditingController(text: e?.name ?? '');
    _initial = TextEditingController();
    _note = TextEditingController(text: e?.note ?? '');
    _type = e?.type ?? widget.initialType ?? 'bank';
    _currency = e?.currency ?? baseCurrency;
    _includeInTotal = e?.includeInTotal ?? true;
    final existingRate = data.currencyRates[_currency] ?? e?.exchangeRateHundredths;
    _rate = TextEditingController(text: formatRateHundredths(existingRate));
  }

  @override
  void dispose() {
    _name.dispose();
    _initial.dispose();
    _rate.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickCurrency() async {
    if (widget.edit?.isCurrencyLocked == true) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CurrencyPickerSheet(selected: _currency),
    );
    if (picked == null || picked == _currency || !mounted) return;
    final data = context.read<AppData>();
    setState(() {
      _currency = picked;
      final savedRate = data.currencyRates[_currency];
      _rate.text = formatRateHundredths(savedRate);
      if (_initial.text.trim().isNotEmpty) {
        _initial.value = CurrencyInputFormatter(_currency).formatEditUpdate(
          TextEditingValue.empty,
          TextEditingValue(text: _initial.text),
        );
      }
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return showInfo(context, 'Nhập tên ví');

    int? rateHundredths;
    if (_currency != baseCurrency) {
      rateHundredths = parseRateHundredths(_rate.text);
      if (rateHundredths == null || rateHundredths <= 0) {
        return showInfo(context, 'Nhập tỷ giá quy đổi hợp lệ (1 $_currency = ___ ₫)');
      }
      if (rateHundredths > maxMoney) {
        return showInfo(context, 'Tỷ giá vượt giới hạn cho phép');
      }
    }

    final initial = widget.edit == null ? (parseCurrencyInput(_initial.text, _currency) ?? 0) : 0;
    if (widget.edit == null && initial > maxMoney) {
      return showInfo(context, 'Số dư ban đầu vượt giới hạn cho phép');
    }

    final note = _note.text.trim();
    final api = context.read<ApiClient>();
    final data = context.read<AppData>();
    try {
      if (widget.edit == null) {
        await api.post('/wallets', {
          'name': name,
          'type': _type,
          'currency': _currency,
          if (rateHundredths != null) 'exchange_rate_hundredths': rateHundredths,
          'initial_balance': initial,
          'note': note,
          'include_in_total': _includeInTotal,
        });
      } else {
        await api.patch('/wallets/${widget.edit!.id}', {
          'name': name,
          'type': _type,
          if (!widget.edit!.isCurrencyLocked) 'currency': _currency,
          if (rateHundredths != null) 'exchange_rate_hundredths': rateHundredths,
          'note': note,
          'include_in_total': _includeInTotal,
        });
      }
      await data.reloadWallets();
      await data.afterTxChange();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lockedCurrency = widget.edit?.isCurrencyLocked == true;
    final curInfo = currencyInfo(_currency);

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.edit == null ? 'Thêm ví' : 'Sửa ví', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            // 1. Tên ví
            TextField(
              controller: _name,
              inputFormatters: const [MaxLengthFormatter(50)],
              buildCounter: lengthCounter(_name, 50),
              decoration: const InputDecoration(labelText: 'Tên ví', hintText: 'vd: MoMo, Vietcombank'),
            ),
            const SizedBox(height: 6),
            // 2. Loại ví
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Tiền mặt'), icon: Icon(Icons.payments_outlined)),
                ButtonSegment(value: 'bank', label: Text('Ngân hàng'), icon: Icon(Icons.account_balance_outlined)),
                ButtonSegment(value: 'ewallet', label: Text('Ví điện tử'), icon: Icon(Icons.phone_iphone)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 12),
            // 3. Đơn vị tiền tệ
            InkWell(
              key: const ValueKey('wallet_currency_picker'),
              borderRadius: BorderRadius.circular(14),
              onTap: lockedCurrency ? null : _pickCurrency,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Đơn vị tiền tệ',
                  enabled: !lockedCurrency,
                  suffixIcon: Icon(lockedCurrency ? Icons.lock_outline_rounded : Icons.keyboard_arrow_down_rounded),
                  helperText: lockedCurrency
                      ? 'Không thể đổi đơn vị tiền tệ khi ví đã có giao dịch hoặc số dư khác 0'
                      : null,
                  helperMaxLines: 2,
                ),
                child: Text(
                  curInfo.pickerLabel,
                  style: TextStyle(color: lockedCurrency ? context.muted : context.cs.onSurface),
                ),
              ),
            ),
            // 4. Tỷ giá (chỉ khi ví khác tiền tệ cơ sở VND)
            if (_currency != baseCurrency) ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('wallet_exchange_rate_field'),
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                inputFormatters: [CurrencyInputFormatter('USD')],
                decoration: InputDecoration(
                  labelText: 'Tỷ giá quy đổi',
                  prefixText: '1 $_currency = ',
                  suffixText: '₫',
                  helperText: 'Áp dụng chung cho mọi ví $_currency',
                ),
              ),
            ],
            // 5. Số dư ban đầu (chỉ khi tạo mới - giữ nguyên hành vi hiện có của form)
            if (widget.edit == null) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _initial,
                keyboardType: moneyKeyboardFor(_currency),
                textInputAction: TextInputAction.next,
                inputFormatters: [CurrencyInputFormatter(_currency)],
                decoration: InputDecoration(
                  labelText: 'Số dư ban đầu',
                  suffixText: currencySymbol(_currency),
                  helperText: 'Ghi thành giao dịch "Số dư ban đầu"',
                ),
              ),
            ],
            // 6. Ghi chú (nhiều dòng, tùy chọn, tối đa 200 ký tự có bộ đếm)
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('wallet_note_field'),
              controller: _note,
              minLines: 2,
              maxLines: 3,
              inputFormatters: const [MaxLengthFormatter(200)],
              buildCounter: lengthCounter(_note, 200),
              decoration: const InputDecoration(
                labelText: 'Ghi chú (không bắt buộc)',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 4),
            // 7. Công tắc "Tính vào tổng tài sản"
            SwitchListTile(
              key: const ValueKey('wallet_include_in_total_switch'),
              contentPadding: EdgeInsets.zero,
              value: _includeInTotal,
              onChanged: (v) => setState(() => _includeInTotal = v),
              title: const Text('Tính vào tổng tài sản'),
              subtitle: Text(
                'Tắt: số dư ví này không được cộng vào Tổng số dư ở màn Tổng quan. '
                'Giao dịch của ví vẫn tính trong Thu/Chi, Chênh lệch và Báo cáo.',
                style: TextStyle(fontSize: 12, color: context.muted),
              ),
            ),
            const SizedBox(height: 16),
            // 8. Lưu
            BusyButton(label: 'Lưu', onPressed: _save),
          ],
        ),
      ),
    );
  }
}

class _CurrencyPickerSheet extends StatefulWidget {
  final String selected;
  const _CurrencyPickerSheet({required this.selected});
  @override
  State<_CurrencyPickerSheet> createState() => _CurrencyPickerSheetState();
}

class _CurrencyPickerSheetState extends State<_CurrencyPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = supportedCurrencies.where((c) {
      if (q.isEmpty) return true;
      return c.code.toLowerCase().contains(q) ||
          c.name.toLowerCase().contains(q) ||
          c.symbol.toLowerCase().contains(q);
    }).toList();

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.72),
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: TextField(
                  autofocus: false,
                  decoration: const InputDecoration(
                    hintText: 'Tìm mã hoặc tên tiền tệ (vd: USD, Yên...)',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  itemBuilder: (c, i) {
                    final item = filtered[i];
                    final isSel = item.code == widget.selected;
                    return ListTile(
                      selected: isSel,
                      title: Text(item.pickerLabel),
                      trailing: isSel ? Icon(Icons.check_rounded, color: context.cs.primary) : null,
                      onTap: () => Navigator.pop(context, item.code),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
