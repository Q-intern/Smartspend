import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'format.dart';

/// Đặc tả tiền tệ ISO 4217 tĩnh (không thêm thư viện ngoài).
class CurrencyInfo {
  final String code;
  final String name;
  final String symbol;
  final int decimals;
  const CurrencyInfo(this.code, this.name, this.symbol, this.decimals);

  /// Hiển thị chuẩn trong danh sách chọn: "VND - Đồng Việt Nam (₫)".
  String get pickerLabel => '$code - $name ($symbol)';
}

const baseCurrency = 'VND';

const supportedCurrencies = <CurrencyInfo>[
  CurrencyInfo('VND', 'Đồng Việt Nam', '₫', 0),
  CurrencyInfo('USD', 'Đô la Mỹ', r'$', 2),
  CurrencyInfo('EUR', 'Euro', '€', 2),
  CurrencyInfo('JPY', 'Yên Nhật', '¥', 0),
  CurrencyInfo('KRW', 'Won Hàn Quốc', '₩', 0),
  CurrencyInfo('CNY', 'Nhân dân tệ', '¥', 2),
  CurrencyInfo('GBP', 'Bảng Anh', '£', 2),
  CurrencyInfo('AUD', 'Đô la Úc', r'A$', 2),
  CurrencyInfo('SGD', 'Đô la Singapore', r'S$', 2),
  CurrencyInfo('THB', 'Baht Thái', '฿', 2),
];

final _currencyMap = <String, CurrencyInfo>{
  for (final c in supportedCurrencies) c.code: c,
};

CurrencyInfo currencyInfo(String? code) => _currencyMap[(code ?? baseCurrency).toUpperCase()] ?? supportedCurrencies.first;

int currencyDecimals(String? code) => currencyInfo(code).decimals;

String currencySymbol(String? code) {
  final info = currencyInfo(code);
  return info.code == 'VND' ? 'đ' : info.symbol;
}

final _intVi = NumberFormat.decimalPattern('vi');

/// Định dạng số tiền theo đơn vị nhỏ nhất của [currency] (VND: 1 đồng; USD: 1 cent) theo locale tiếng Việt.
/// Khi [approx] = true, thêm tiền tố "≈ " (dùng cho số tổng hợp quy đổi có ví ngoại tệ tham gia).
String formatCurrency(
  int minorAmount, {
  String currency = baseCurrency,
  bool sign = false,
  bool approx = false,
  bool short = false,
}) {
  final info = currencyInfo(currency);
  final approxPrefix = approx ? '≈ ' : '';
  if (info.code == 'VND') {
    final s = short ? vndShort(minorAmount) : vnd(minorAmount, sign: sign);
    return '$approxPrefix$s';
  }
  final prefix = minorAmount < 0 ? '-' : (sign && minorAmount > 0 ? '+' : '');
  final abs = minorAmount.abs();
  if (info.decimals == 0) {
    return '$approxPrefix$prefix${_intVi.format(abs)} ${info.symbol}';
  }
  final scale = info.decimals == 2 ? 100 : 1;
  final whole = abs ~/ scale;
  final frac = (abs % scale).toString().padLeft(info.decimals, '0');
  return '$approxPrefix$prefix${_intVi.format(whole)},$frac ${info.symbol}';
}

/// Chuỗi hiển thị trong ô nhập số tiền khi mở form sửa.
String formatMinorForInput(int? minorAmount, String? currency) {
  if (minorAmount == null) return '';
  final info = currencyInfo(currency);
  final abs = minorAmount.abs();
  if (info.decimals == 0) return _intVi.format(abs);
  final whole = abs ~/ 100;
  final frac = abs % 100;
  if (frac == 0) return _intVi.format(whole);
  return '${_intVi.format(whole)},${frac.toString().padLeft(2, '0')}';
}

/// Phân tích chuỗi người dùng nhập theo tiền tệ thành số nguyên ở đơn vị nhỏ nhất.
/// Ví dụ: VND "50.000" -> 50000; USD "12,5" hoặc "12,50" -> 1250; USD "1.250,50" -> 125050.
int? parseCurrencyInput(String raw, String? currency) {
  final info = currencyInfo(currency);
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (info.decimals == 0) {
    return parseMoney(trimmed);
  }
  String wholePart;
  String fracPart = '';
  if (trimmed.contains(',')) {
    final idx = trimmed.indexOf(',');
    wholePart = trimmed.substring(0, idx);
    fracPart = trimmed.substring(idx + 1);
  } else if (RegExp(r'^\d+\.\d{1,2}$').hasMatch(trimmed)) {
    // Trường hợp dán chuỗi "12.50" (không có dấu chấm phân cách hàng nghìn).
    final idx = trimmed.indexOf('.');
    wholePart = trimmed.substring(0, idx);
    fracPart = trimmed.substring(idx + 1);
  } else {
    wholePart = trimmed;
  }
  final wholeDigits = wholePart.replaceAll(RegExp(r'[^0-9]'), '');
  final fracDigits = fracPart.replaceAll(RegExp(r'[^0-9]'), '');
  if (wholeDigits.isEmpty && fracDigits.isEmpty) return null;
  final whole = wholeDigits.isEmpty ? 0 : int.tryParse(wholeDigits);
  if (whole == null) return null;
  final paddedFrac = fracDigits.isEmpty
      ? 0
      : int.parse(fracDigits.length >= 2 ? fracDigits.substring(0, 2) : fracDigits.padRight(2, '0'));
  return whole * 100 + paddedFrac;
}

/// Định dạng tỷ giá lưu dạng phần trăm đồng (rate_hundredths): 2540000 -> "25.400", 1850 -> "18,5".
String formatRateHundredths(int? rateHundredths) {
  if (rateHundredths == null || rateHundredths <= 0) return '';
  final whole = rateHundredths ~/ 100;
  final frac = rateHundredths % 100;
  if (frac == 0) return _intVi.format(whole);
  final fracStr = frac % 10 == 0 ? '${frac ~/ 10}' : frac.toString().padLeft(2, '0');
  return '${_intVi.format(whole)},$fracStr';
}

/// Phân tích ô tỷ giá "1 USD = ___ ₫" sang rate_hundredths (số nguyên, không dùng double).
int? parseRateHundredths(String raw) => parseCurrencyInput(raw, 'USD');

/// Quy đổi số tiền từ đơn vị nhỏ nhất của [currency] về đồng VND bằng số học BigInt (làm tròn half-up).
int convertMinorToVnd(int minorAmount, String? currency, int? rateHundredths) {
  final info = currencyInfo(currency);
  if (info.code == 'VND' || minorAmount == 0) return minorAmount;
  final rate = rateHundredths ?? 0;
  if (rate <= 0) return 0;
  final divisor = info.decimals == 0 ? 100 : 10000;
  final num = BigInt.from(minorAmount.abs()) * BigInt.from(rate);
  final rounded = (num + BigInt.from(divisor ~/ 2)) ~/ BigInt.from(divisor);
  return minorAmount < 0 ? -rounded.toInt() : rounded.toInt();
}

/// Quy đổi số tiền giữa 2 loại tiền tệ dựa trên bảng tỷ giá [rates] (mã tiền tệ -> rate_hundredths).
int? convertBetweenCurrencies(
  int amountMinor, {
  required String fromCurrency,
  required String toCurrency,
  required Map<String, int> rates,
}) {
  final from = currencyInfo(fromCurrency);
  final to = currencyInfo(toCurrency);
  if (from.code == to.code) return amountMinor;
  if (amountMinor <= 0) return null;

  final int vndAmount;
  if (from.code == 'VND') {
    vndAmount = amountMinor;
  } else {
    final fromRate = rates[from.code];
    if (fromRate == null || fromRate <= 0) return null;
    vndAmount = convertMinorToVnd(amountMinor, from.code, fromRate);
  }
  if (to.code == 'VND') return vndAmount;

  final toRate = rates[to.code];
  if (toRate == null || toRate <= 0) return null;
  final mul = to.decimals == 0 ? 100 : 10000;
  final num = BigInt.from(vndAmount) * BigInt.from(mul);
  final out = (num + BigInt.from(toRate ~/ 2)) ~/ BigInt.from(toRate);
  return out.toInt();
}

/// Bộ định dạng nhập số tiền theo tiền tệ:
/// - VND/JPY/KRW (0 chữ số lẻ): "50000" -> "50.000".
/// - USD/EUR/... (2 chữ số lẻ): cho phép nhập phần thập phân sau dấu phẩy (hoặc dấu chấm cuối câu tự đổi sang phẩy).
class CurrencyInputFormatter extends TextInputFormatter {
  final String currency;
  CurrencyInputFormatter([this.currency = baseCurrency]);

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final decimals = currencyDecimals(currency);
    final raw = newValue.text;
    if (raw.isEmpty) return const TextEditingValue(text: '');

    if (decimals == 0) {
      final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.isEmpty) return const TextEditingValue(text: '');
      final n = int.parse(digits.length > 11 ? digits.substring(0, 11) : digits);
      final t = _intVi.format(n);
      return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
    }

    // Nếu người dùng vừa bấm '.' trên bàn phím số khi chưa có ',', chuyển dấu '.' vừa gõ thành ','.
    var normalized = raw;
    if (!oldValue.text.contains(',') && !raw.contains(',') && raw.length == oldValue.text.length + 1 && raw.endsWith('.')) {
      normalized = '${raw.substring(0, raw.length - 1)},';
    }

    final commaIdx = normalized.indexOf(',');
    final wholeRaw = commaIdx >= 0 ? normalized.substring(0, commaIdx) : normalized;
    final fracRaw = commaIdx >= 0 ? normalized.substring(commaIdx + 1) : null;

    var wholeDigits = wholeRaw.replaceAll(RegExp(r'[^0-9]'), '');
    if (wholeDigits.length > 9) wholeDigits = wholeDigits.substring(0, 9);
    final wholeFormatted = wholeDigits.isEmpty ? (fracRaw != null ? '0' : '') : _intVi.format(int.parse(wholeDigits));

    if (fracRaw == null) {
      return TextEditingValue(text: wholeFormatted, selection: TextSelection.collapsed(offset: wholeFormatted.length));
    }
    var fracDigits = fracRaw.replaceAll(RegExp(r'[^0-9]'), '');
    if (fracDigits.length > decimals) fracDigits = fracDigits.substring(0, decimals);
    final out = '$wholeFormatted,$fracDigits';
    return TextEditingValue(text: out, selection: TextSelection.collapsed(offset: out.length));
  }
}
