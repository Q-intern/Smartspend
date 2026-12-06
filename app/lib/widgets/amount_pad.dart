import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/currencies.dart';
import '../core/theme.dart';

/// Biểu thức số tiền trên bàn phím số lớn: chỉ gồm số, dấu phẩy thập phân (tiền có xu) và phép cộng, trừ,
/// vd "45000+25000-5000". Tính bằng số nguyên ở đơn vị nhỏ nhất của tiền tệ (không dùng số thực).
class AmountExpr {
  final String currency;
  String text;
  AmountExpr(this.currency, [this.text = '']);

  static const maxDigits = 12;
  int get _decimals => currencyDecimals(currency);
  bool get _endsWithOp => text.endsWith('+') || text.endsWith('-');
  String get _lastNumber => text.split(RegExp(r'[+-]')).last;
  bool get hasOperator => text.contains(RegExp(r'[+-]'));

  void digit(String d) {
    final n = _lastNumber;
    if (n.contains(',')) {
      if (n.split(',').last.length >= _decimals) return;
    } else {
      if (n.length >= maxDigits) return;
      if (n == '0') text = text.substring(0, text.length - 1); // bỏ số 0 đứng đầu
    }
    text += d;
  }

  void thousand() {
    final n = _lastNumber;
    if (n.isEmpty || n.contains(',') || n == '0' || n.length + 3 > maxDigits) return;
    text += '000';
  }

  void comma() {
    if (_decimals == 0) return;
    final n = _lastNumber;
    if (n.contains(',')) return;
    text += n.isEmpty ? '0,' : ',';
  }

  void op(String o) {
    if (text.isEmpty) return;
    if (_endsWithOp) text = text.substring(0, text.length - 1);
    if (text.endsWith(',')) text = text.substring(0, text.length - 1);
    text += o;
  }

  void backspace() {
    if (text.isNotEmpty) text = text.substring(0, text.length - 1);
  }

  void clear() => text = '';

  /// Kết quả (đơn vị nhỏ nhất); null khi chưa nhập gì.
  int? get value {
    if (text.isEmpty) return null;
    var total = 0;
    for (final m in RegExp(r'([+-]?)([0-9,]*)').allMatches(text)) {
      if (m.group(0)!.isEmpty) continue;
      final v = parseCurrencyInput(m.group(2)!, currency) ?? 0;
      total += m.group(1) == '-' ? -v : v;
    }
    return total;
  }

  /// "45000+25000" hiển thị thành "45.000 + 25.000".
  String get display {
    if (text.isEmpty) return '0';
    final parts = <String>[];
    for (final m in RegExp(r'([+-]?)([0-9,]*)').allMatches(text)) {
      if (m.group(0)!.isEmpty) continue;
      final raw = m.group(2)!;
      final whole = raw.split(',').first;
      final frac = raw.contains(',') ? ',${raw.split(',').last}' : '';
      final w = whole.isEmpty ? '' : formatMinorForInput(int.parse(whole) * (_decimals == 0 ? 1 : 100), currency);
      parts.add('${m.group(1) == '' ? '' : ' ${m.group(1) == '-' ? '−' : '+'} '}$w$frac');
    }
    return parts.join();
  }

  /// Đưa kết quả về lại thành biểu thức (sau khi bấm "=").
  void collapse() {
    final v = value;
    if (v == null || !hasOperator) return;
    if (v <= 0) {
      text = '';
      return;
    }
    final s = formatMinorForInput(v, currency).replaceAll('.', '');
    text = s;
  }
}

/// Bàn phím số lớn để nhập số tiền: nút to, có 000, cộng trừ ngay khi nhập (vd tổng nhiều món),
/// và các nút cộng nhanh với tiền VND. Trả về số tiền ở đơn vị nhỏ nhất, hoặc null nếu người dùng đóng.
Future<int?> showAmountPad(BuildContext context, {required String currency, int? initial, Color? color}) =>
    showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AmountPad(currency: currency, initial: initial, color: color),
    );

class AmountPad extends StatefulWidget {
  final String currency;
  final int? initial;
  final Color? color;
  const AmountPad({super.key, required this.currency, this.initial, this.color});
  @override
  State<AmountPad> createState() => _AmountPadState();
}

class _AmountPadState extends State<AmountPad> {
  late final AmountExpr _e = AmountExpr(
      widget.currency, widget.initial == null || widget.initial! <= 0 ? '' : formatMinorForInput(widget.initial, widget.currency).replaceAll('.', ''));

  void _tap(void Function() f) {
    HapticFeedback.selectionClick();
    setState(f);
  }

  void _done() {
    final v = _e.value;
    if (v == null || v <= 0) return;
    Navigator.pop(context, v);
  }

  void _quickAdd(int minor) => _tap(() {
        final cur = _e.value ?? 0;
        _e.text = formatMinorForInput(cur + minor, widget.currency).replaceAll('.', '');
      });

  Widget _key(String label, VoidCallback onTap, {IconData? icon, Color? bg, Color? fg, Key? key, VoidCallback? onLong}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            height: 58,
            child: FilledButton.tonal(
              key: key ?? ValueKey('pad_$label'),
              style: FilledButton.styleFrom(
                padding: EdgeInsets.zero,
                backgroundColor: bg,
                foregroundColor: fg,
                textStyle: const TextStyle(fontFamily: 'Lexend', fontSize: 24, fontWeight: FontWeight.w600),
              ),
              onPressed: onTap,
              onLongPress: onLong,
              child: icon != null ? Icon(icon, size: 26) : Text(label),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final v = _e.value;
    final valid = v != null && v > 0;
    final color = widget.color ?? context.cs.primary;
    final decimals = currencyDecimals(widget.currency);
    final opBg = context.cs.secondaryContainer;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Số tiền', style: TextStyle(color: context.muted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text('${_e.display} ${currencySymbol(widget.currency)}',
                key: const ValueKey('pad_display'),
                style: TextStyle(fontSize: 38, fontWeight: FontWeight.w800, color: color, fontFamily: 'Lexend')),
          ),
          SizedBox(
            height: 22,
            child: _e.hasOperator
                ? Text(v == null ? '' : (v > 0 ? '= ${formatMinorForInput(v, widget.currency)} ${currencySymbol(widget.currency)}' : 'Kết quả phải lớn hơn 0'),
                    textAlign: TextAlign.right,
                    style: TextStyle(color: v != null && v > 0 ? context.muted : context.expenseColor))
                : null,
          ),
          if (widget.currency == 'VND') ...[
            const SizedBox(height: 4),
            Row(children: [
              for (final k in const [10000, 20000, 50000, 100000, 500000])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: OutlinedButton(
                      key: ValueKey('pad_quick_$k'),
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36), padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                      onPressed: () => _quickAdd(k),
                      child: Text('+${k ~/ 1000}k', style: const TextStyle(fontSize: 13.5)),
                    ),
                  ),
                ),
            ]),
          ],
          const SizedBox(height: 8),
          Row(children: [_key('7', () => _tap(() => _e.digit('7'))), _key('8', () => _tap(() => _e.digit('8'))), _key('9', () => _tap(() => _e.digit('9'))),
            _key('⌫', () => _tap(_e.backspace), icon: Icons.backspace_outlined, onLong: () => _tap(_e.clear), key: const ValueKey('pad_back'))]),
          Row(children: [_key('4', () => _tap(() => _e.digit('4'))), _key('5', () => _tap(() => _e.digit('5'))), _key('6', () => _tap(() => _e.digit('6'))),
            _key('+', () => _tap(() => _e.op('+')), bg: opBg)]),
          Row(children: [_key('1', () => _tap(() => _e.digit('1'))), _key('2', () => _tap(() => _e.digit('2'))), _key('3', () => _tap(() => _e.digit('3'))),
            _key('−', () => _tap(() => _e.op('-')), bg: opBg, key: const ValueKey('pad_minus'))]),
          Row(children: [
            decimals > 0 ? _key(',', () => _tap(_e.comma)) : _key('000', () => _tap(_e.thousand)),
            _key('0', () => _tap(() => _e.digit('0'))),
            _key('C', () => _tap(_e.clear), key: const ValueKey('pad_clear')),
            _key('=', () => _tap(_e.collapse), bg: opBg, key: const ValueKey('pad_equals')),
          ]),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('pad_done'),
            onPressed: valid ? _done : null,
            icon: const Icon(Icons.check_rounded),
            label: Text(valid ? 'Xong · ${formatMinorForInput(v, widget.currency)} ${currencySymbol(widget.currency)}' : 'Nhập số tiền'),
          ),
        ]),
      ),
    );
  }
}
