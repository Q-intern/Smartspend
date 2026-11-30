/// Danh mục tiền tệ ISO 4217 tĩnh và phép quy đổi số nguyên (không dùng double).
class CurrencySpec {
  final String code;
  final String name;
  final String symbol;
  final int decimals;
  const CurrencySpec(this.code, this.name, this.symbol, this.decimals);
}

const supportedCurrencies = <CurrencySpec>[
  CurrencySpec('VND', 'Đồng Việt Nam', '₫', 0),
  CurrencySpec('USD', 'Đô la Mỹ', r'$', 2),
  CurrencySpec('EUR', 'Euro', '€', 2),
  CurrencySpec('JPY', 'Yên Nhật', '¥', 0),
  CurrencySpec('KRW', 'Won Hàn Quốc', '₩', 0),
  CurrencySpec('CNY', 'Nhân dân tệ', '¥', 2),
  CurrencySpec('GBP', 'Bảng Anh', '£', 2),
  CurrencySpec('AUD', 'Đô la Úc', r'A$', 2),
  CurrencySpec('SGD', 'Đô la Singapore', r'S$', 2),
  CurrencySpec('THB', 'Baht Thái', '฿', 2),
];

final currencyByCode = <String, CurrencySpec>{
  for (final c in supportedCurrencies) c.code: c,
};

bool isSupportedCurrency(String code) => currencyByCode.containsKey(code);

int currencyDecimals(String code) => currencyByCode[code]?.decimals ?? 0;

/// Quy đổi [amountMinor] (đơn vị nhỏ nhất của [currency]) sang đồng VND bằng số học BigInt (làm tròn half-up).
/// [rateHundredths] = tỷ giá * 100 (vd 1 USD = 25.400₫ -> 2540000).
int convertMinorToVnd(int amountMinor, String currency, int? rateHundredths) {
  if (currency == 'VND' || amountMinor == 0) return amountMinor;
  final rate = rateHundredths ?? 0;
  if (rate <= 0) return 0;
  final scale = currencyDecimals(currency) == 0 ? 100 : 10000;
  final num = BigInt.from(amountMinor.abs()) * BigInt.from(rate);
  final rounded = (num + BigInt.from(scale ~/ 2)) ~/ BigInt.from(scale);
  return amountMinor < 0 ? -rounded.toInt() : rounded.toInt();
}
