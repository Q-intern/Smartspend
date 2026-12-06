import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/currencies.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_data.dart';
import '../widgets/amount_pad.dart';
import '../widgets/common.dart';
import '../widgets/tx_editor.dart';
import 'wallet_screens.dart';

/// Màn hình Thêm / Sửa giao dịch và Chuyển tiền giữa các ví (dùng chung 1 form duy nhất cho Chi / Thu / Chuyển khoản).
class TxFormScreen extends StatefulWidget {
  final Tx? edit;
  final List<Uint8List>? initialImages;
  /// 'expense' | 'income' | 'transfer'
  final String? initialMode;

  const TxFormScreen({
    super.key,
    this.edit,
    this.initialImages,
    this.initialMode,
  });

  @override
  State<TxFormScreen> createState() => _TxFormScreenState();
}

class _TxFormScreenState extends State<TxFormScreen> {
  late final TxDraft _d;
  late final List<Uint8List> _images = [...?widget.initialImages];
  late String _mode; // 'expense' | 'income' | 'transfer'

  // Trạng thái dùng cho chế độ Chuyển khoản (Mục 11)
  final String _transferKey = const Uuid().v4();
  String? _fromWalletId;
  String? _toWalletId;
  late final TextEditingController _transferAmount;
  late final TextEditingController _transferToAmount;
  late final TextEditingController _transferNote;
  late DateTime _transferAt;
  /// Như ô số tiền thu/chi: mặc định chạm mở bàn phím số lớn, có nút chuyển sang bàn phím của máy.
  bool _transferSystemKeyboard = false;
  final _transferAmountFocus = FocusNode();
  bool _toAmountEditedManually = false;

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    if (e != null && e.isTransfer) {
      _mode = 'transfer';
      _d = TxDraft();
      _fromWalletId = e.walletId;
      _toWalletId = e.toWalletId;
      _transferAmount = TextEditingController(text: formatMinorForInput(e.amount, e.walletCurrency));
      _transferToAmount = TextEditingController(
        text: formatMinorForInput(e.toAmount ?? e.amount, e.toWalletCurrency ?? e.walletCurrency),
      );
      _transferNote = TextEditingController(text: e.note ?? '');
      _transferAt = e.occurredAt;
      _toAmountEditedManually = true;
    } else {
      _mode = widget.initialMode ?? e?.type ?? 'expense';
      _d = e == null
          ? TxDraft(type: _mode == 'income' ? 'income' : 'expense')
          : TxDraft(
              type: e.type,
              amount: e.amount,
              categoryId: e.categoryId,
              walletId: e.walletId,
              note: e.note,
              occurredAt: e.occurredAt,
            );
      _transferAmount = TextEditingController();
      _transferToAmount = TextEditingController();
      _transferNote = TextEditingController();
      _transferAt = DateTime.now();
    }
  }

  @override
  void dispose() {
    _transferAmount.dispose();
    _transferToAmount.dispose();
    _transferNote.dispose();
    _transferAmountFocus.dispose();
    super.dispose();
  }

  void _initTransferWalletsIfNeeded(AppData data) {
    final active = data.activeWallets;
    final origFrom = data.walletById(widget.edit?.walletId);
    final origTo = data.walletById(widget.edit?.toWalletId);
    final candidates = <Wallet>[
      ...active,
      if (origFrom != null && origFrom.isArchived && !active.any((w) => w.id == origFrom.id)) origFrom,
      if (origTo != null && origTo.isArchived && !active.any((w) => w.id == origTo.id)) origTo,
    ];
    if (_fromWalletId == null && candidates.isNotEmpty) {
      _fromWalletId = candidates.first.id;
    }
    if ((_toWalletId == null || _toWalletId == _fromWalletId) && candidates.length >= 2) {
      _toWalletId = candidates.firstWhere((w) => w.id != _fromWalletId).id;
    }
  }

  void _recalcReceivedIfAuto(AppData data) {
    final fromW = data.walletById(_fromWalletId);
    final toW = data.walletById(_toWalletId);
    if (fromW == null || toW == null) return;
    if (fromW.currency == toW.currency) return;
    if (_toAmountEditedManually) return;
    final srcAmt = parseCurrencyInput(_transferAmount.text, fromW.currency);
    if (srcAmt == null || srcAmt <= 0) {
      _transferToAmount.text = '';
      return;
    }
    final converted = convertBetweenCurrencies(
      srcAmt,
      fromCurrency: fromW.currency,
      toCurrency: toW.currency,
      rates: data.currencyRates,
    );
    if (converted != null && converted > 0) {
      _transferToAmount.text = formatMinorForInput(converted, toW.currency);
    }
  }

  void _swapTransferWallets(AppData data) {
    if (_fromWalletId == null || _toWalletId == null) return;
    setState(() {
      final tmp = _fromWalletId;
      _fromWalletId = _toWalletId;
      _toWalletId = tmp;
      _toAmountEditedManually = false;
      final fromCur = data.walletById(_fromWalletId)?.currency ?? baseCurrency;
      _transferAmount.value = CurrencyInputFormatter(fromCur).formatEditUpdate(
        TextEditingValue.empty,
        TextEditingValue(text: _transferAmount.text),
      );
      _recalcReceivedIfAuto(data);
    });
  }

  Future<void> _pickTransferDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _transferAt.isAfter(now) ? now : _transferAt,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_transferAt));
    var dt = DateTime(date.year, date.month, date.day, time?.hour ?? _transferAt.hour, time?.minute ?? _transferAt.minute);
    if (dt.isAfter(now)) dt = now;
    setState(() => _transferAt = dt);
  }

  Future<void> _pickTransferWallet({required bool isSource}) async {
    final data = context.read<AppData>();
    final origFrom = data.walletById(widget.edit?.walletId);
    final origTo = data.walletById(widget.edit?.toWalletId);
    final list = <Wallet>[
      ...data.activeWallets,
      if (origFrom != null && origFrom.isArchived && !data.activeWallets.any((w) => w.id == origFrom.id)) origFrom,
      if (origTo != null && origTo.isArchived && !data.activeWallets.any((w) => w.id == origTo.id)) origTo,
    ];
    final currentId = isSource ? _fromWalletId : _toWalletId;
    final blockedId = isSource ? _toWalletId : _fromWalletId;

    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                isSource ? 'Chọn ví nguồn (Từ ví)' : 'Chọn ví nhận (Đến ví)',
                style: Theme.of(sheetCtx).textTheme.titleLarge,
              ),
            ),
            for (final w in list)
              ListTile(
                enabled: w.id != blockedId,
                selected: w.id == currentId,
                leading: CircleAvatar(
                  backgroundColor: sheetCtx.cs.primary.withValues(alpha: 0.12),
                  child: Icon(walletIcon(w.type), color: sheetCtx.cs.primary),
                ),
                title: Text(w.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  w.id == blockedId
                      ? '${w.typeLabel} · Đang chọn ở ô còn lại'
                      : (w.currency == 'VND' ? w.typeLabel : '${w.typeLabel} · ${w.currency}'),
                  style: TextStyle(color: sheetCtx.muted, fontSize: 12.5),
                ),
                trailing: Money(
                  w.balance,
                  currency: w.currency,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: w.id == blockedId ? sheetCtx.muted : (w.balance < 0 ? sheetCtx.expenseColor : null),
                  ),
                ),
                onTap: w.id == blockedId ? null : () => Navigator.pop(sheetCtx, w.id),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isSource) {
        _fromWalletId = picked;
        final fromCur = data.walletById(picked)?.currency ?? baseCurrency;
        _transferAmount.value = CurrencyInputFormatter(fromCur).formatEditUpdate(
          TextEditingValue.empty,
          TextEditingValue(text: _transferAmount.text),
        );
      } else {
        _toWalletId = picked;
      }
      _toAmountEditedManually = false;
      _recalcReceivedIfAuto(data);
    });
  }

  Future<void> _saveNormal() async {
    if (_d.amount == null || _d.amount! <= 0) return showInfo(context, 'Nhập số tiền lớn hơn 0');
    if (_d.amount! > maxMoney) return showInfo(context, 'Số tiền vượt giới hạn tối đa');
    if (_d.categoryId == null) return showInfo(context, 'Chọn danh mục');
    if (_d.walletId == null) return showInfo(context, 'Chọn ví');
    final data = context.read<AppData>();
    try {
      if (widget.edit == null) {
        final (_, warnings, failed) = await data.createTx(_d, images: _images);
        if (!mounted) return;
        Navigator.pop(context, true);
        showInfo(
          context,
          [
            'Đã lưu giao dịch',
            if (warnings.contains('over_balance')) 'khoản chi vượt số dư ví',
            if (failed > 0) '$failed ảnh chưa tải lên (mở giao dịch để thử lại)',
          ].join(' · '),
        );
      } else {
        await context.read<ApiClient>().patch('/transactions/${widget.edit!.id}', {
          'type': _d.type,
          'amount': _d.amount,
          'category_id': _d.categoryId,
          'wallet_id': _d.walletId,
          'occurred_at': _d.occurredAt.toUtc().toIso8601String(),
          'note': (_d.note ?? '').trim().isEmpty ? null : _d.note!.trim(),
        });
        await data.afterTxChange();
        if (!mounted) return;
        Navigator.pop(context, true);
        showInfo(context, 'Đã cập nhật giao dịch');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _saveTransfer() async {
    final data = context.read<AppData>();
    if (widget.edit == null && data.activeWallets.length < 2) {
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
      if (add == true && mounted) await openWalletForm(context);
      return;
    }

    final fromW = data.walletById(_fromWalletId);
    final toW = data.walletById(_toWalletId);
    if (fromW == null || toW == null) return showInfo(context, 'Chọn ví nguồn và ví nhận');
    if (fromW.id == toW.id) return showInfo(context, 'Ví nguồn và ví nhận phải khác nhau');

    final amount = parseCurrencyInput(_transferAmount.text, fromW.currency);
    if (amount == null || amount <= 0) return showInfo(context, 'Nhập số tiền chuyển lớn hơn 0');
    if (amount > maxMoney) return showInfo(context, 'Số tiền vượt giới hạn tối đa');

    final crossCurrency = fromW.currency != toW.currency;
    int? toAmount;
    if (crossCurrency) {
      toAmount = parseCurrencyInput(_transferToAmount.text, toW.currency);
      if (toAmount == null || toAmount <= 0) return showInfo(context, 'Nhập số tiền nhận lớn hơn 0');
      if (toAmount > maxMoney) return showInfo(context, 'Số tiền nhận vượt giới hạn tối đa');
    } else {
      toAmount = amount;
    }

    final orig = widget.edit;
    final availableSource = fromW.balance +
        (orig != null && orig.isTransfer && orig.walletId == fromW.id ? orig.amount : 0) -
        (orig != null && orig.isTransfer && orig.toWalletId == fromW.id ? (orig.toAmount ?? orig.amount) : 0);

    if (amount > availableSource) {
      final ok = await confirm(
        context,
        'Số dư ví nguồn sẽ âm',
        'Số tiền chuyển lớn hơn số dư hiện tại của ví "${fromW.name}". Bạn vẫn muốn chuyển?',
        ok: 'Xác nhận chuyển',
        danger: true,
      );
      if (!ok || !mounted) return;
    }

    try {
      if (orig == null) {
        await data.createTransfer(
          idempotencyKey: _transferKey,
          fromWalletId: fromW.id,
          toWalletId: toW.id,
          amount: amount,
          toAmount: toAmount,
          occurredAt: _transferAt,
          note: _transferNote.text,
        );
        if (!mounted) return;
        Navigator.pop(context, true);
        showInfo(context, 'Đã chuyển tiền giữa các ví');
      } else {
        await data.updateTransfer(
          id: orig.id,
          fromWalletId: fromW.id,
          toWalletId: toW.id,
          amount: amount,
          toAmount: toAmount,
          occurredAt: _transferAt,
          note: _transferNote.text,
        );
        if (!mounted) return;
        Navigator.pop(context, true);
        showInfo(context, 'Đã cập nhật giao dịch chuyển tiền');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _deleteTransfer() async {
    final orig = widget.edit;
    if (orig == null || !orig.isTransfer) return;
    final ok = await confirm(
      context,
      'Xóa giao dịch chuyển tiền?',
      'Cả hai đầu chuyển tiền sẽ bị xóa và số dư hai ví được hoàn lại.',
      ok: 'Xóa',
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await context.read<AppData>().deleteTransfer(orig.id);
      if (!mounted) return;
      Navigator.pop(context, true);
      showInfo(context, 'Đã xóa giao dịch chuyển tiền');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final editing = widget.edit != null;
    final editingTransfer = editing && widget.edit!.isTransfer;
    if (_mode == 'transfer') {
      _initTransferWalletsIfNeeded(data);
    }

    final String title;
    if (editingTransfer) {
      title = 'Sửa chuyển tiền';
    } else if (editing) {
      title = 'Sửa giao dịch';
    } else if (_mode == 'transfer') {
      title = 'Chuyển tiền giữa các ví';
    } else {
      title = 'Thêm giao dịch';
    }

    final String buttonLabel;
    if (_mode == 'transfer') {
      buttonLabel = editingTransfer ? 'Lưu thay đổi' : 'Chuyển tiền';
    } else {
      buttonLabel = editing ? 'Lưu thay đổi' : 'Lưu giao dịch';
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (editingTransfer)
            IconButton(
              tooltip: 'Xóa chuyển tiền',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _deleteTransfer,
            ),
        ],
      ),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (!editing) ...[
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'expense', label: Text('Khoản chi'), icon: Icon(Icons.north_east_rounded)),
                ButtonSegment(value: 'income', label: Text('Khoản thu'), icon: Icon(Icons.south_west_rounded)),
                ButtonSegment(value: 'transfer', label: Text('Chuyển khoản'), icon: Icon(Icons.swap_horiz_rounded)),
              ],
              selected: {_mode},
              onSelectionChanged: (s) async {
                final next = s.first;
                if (next == 'transfer' && data.activeWallets.length < 2) {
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
                  if (!context.mounted || context.read<AppData>().activeWallets.length < 2) return;
                }
                setState(() {
                  _mode = next;
                  if (next == 'expense' || next == 'income') {
                    _d.type = next;
                    if (data.categoryById(_d.categoryId)?.type != next) _d.categoryId = null;
                  }
                });
              },
            ),
            const SizedBox(height: 14),
          ],
          if (_mode == 'transfer')
            _buildTransferBody(context, data)
          else
            TxEditor(
              draft: _d,
              images: editing ? null : _images,
              original: widget.edit,
              showTypeSelector: editing,
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: BusyButton(
            label: buttonLabel,
            onPressed: _mode == 'transfer' ? _saveTransfer : _saveNormal,
          ),
        ),
      ),
    );
  }

  Widget _buildTransferBody(BuildContext context, AppData data) {
    final fromW = data.walletById(_fromWalletId);
    final toW = data.walletById(_toWalletId);
    final fromCur = fromW?.currency ?? baseCurrency;
    final toCur = toW?.currency ?? baseCurrency;
    final crossCurrency = fromW != null && toW != null && fromCur != toCur;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WalletSelectorTile(
          label: 'Từ ví',
          wallet: fromW,
          onTap: () => _pickTransferWallet(isSource: true),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Center(
            child: IconButton.filledTonal(
              tooltip: 'Đổi chỗ hai ví',
              icon: const Icon(Icons.swap_vert_rounded),
              onPressed: () => _swapTransferWallets(data),
            ),
          ),
        ),
        _WalletSelectorTile(
          label: 'Đến ví',
          wallet: toW,
          onTap: () => _pickTransferWallet(isSource: false),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('transfer_amount_field'),
          controller: _transferAmount,
          focusNode: _transferAmountFocus,
          readOnly: !_transferSystemKeyboard,
          showCursor: _transferSystemKeyboard,
          onTap: _transferSystemKeyboard
              ? null
              : () async {
                  final v = await showAmountPad(context,
                      currency: fromCur, initial: parseCurrencyInput(_transferAmount.text, fromCur));
                  if (v == null || !mounted) return;
                  setState(() {
                    _transferAmount.text = formatMinorForInput(v, fromCur);
                    _recalcReceivedIfAuto(data);
                  });
                },
          keyboardType: moneyKeyboardFor(fromCur),
          textInputAction: crossCurrency ? TextInputAction.next : TextInputAction.done,
          inputFormatters: [CurrencyInputFormatter(fromCur)],
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: 'Số tiền',
            suffixText: currencySymbol(fromCur),
            suffixIcon: IconButton(
              key: const ValueKey('transfer_amount_keyboard'),
              tooltip: _transferSystemKeyboard ? 'Dùng bàn phím số lớn' : 'Gõ bằng bàn phím của máy',
              icon: Icon(_transferSystemKeyboard ? Icons.dialpad_rounded : Icons.keyboard_alt_outlined),
              onPressed: () {
                setState(() => _transferSystemKeyboard = !_transferSystemKeyboard);
                if (_transferSystemKeyboard) _transferAmountFocus.requestFocus();
              },
            ),
          ),
          onChanged: (_) => setState(() => _recalcReceivedIfAuto(data)),
        ),
        if (crossCurrency) ...[
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('transfer_to_amount_field'),
            controller: _transferToAmount,
            keyboardType: moneyKeyboardFor(toCur),
            textInputAction: TextInputAction.done,
            inputFormatters: [CurrencyInputFormatter(toCur)],
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              labelText: 'Số tiền nhận (${toW.currency})',
              suffixText: currencySymbol(toCur),
              helperText: 'Điền sẵn theo tỷ giá hiện tại, có thể sửa theo thực tế',
            ),
            onChanged: (_) => _toAmountEditedManually = true,
          ),
        ],
        const SizedBox(height: 14),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
          icon: const Icon(Icons.event_outlined),
          label: Text(fmtDateTime(_transferAt)),
          onPressed: _pickTransferDate,
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _transferNote,
          inputFormatters: const [MaxLengthFormatter(200)],
          buildCounter: lengthCounter(_transferNote, 200),
          maxLines: 2,
          minLines: 1,
          decoration: const InputDecoration(labelText: 'Ghi chú (không bắt buộc)'),
        ),
      ],
    );
  }
}

class _WalletSelectorTile extends StatelessWidget {
  final String label;
  final Wallet? wallet;
  final VoidCallback onTap;
  const _WalletSelectorTile({required this.label, required this.wallet, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: context.cs.primary.withValues(alpha: 0.12),
                child: Icon(w == null ? Icons.account_balance_wallet_outlined : walletIcon(w.type), color: context.cs.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 12, color: context.muted)),
                    const SizedBox(height: 2),
                    Text(
                      w == null ? 'Chọn ví' : w.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    if (w != null)
                      Text(
                        w.currency == 'VND' ? w.typeLabel : '${w.typeLabel} · ${w.currency}',
                        style: TextStyle(fontSize: 12, color: context.muted),
                      ),
                  ],
                ),
              ),
              if (w != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.34),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Money(
                      w.balance,
                      currency: w.currency,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: w.balance < 0 ? context.expenseColor : null,
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              Icon(Icons.keyboard_arrow_down_rounded, color: context.muted),
            ],
          ),
        ),
      ),
    );
  }
}
