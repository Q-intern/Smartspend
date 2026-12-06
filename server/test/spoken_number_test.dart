import 'package:smartspend_server/src/services/vn_text.dart';
import 'package:test/test.dart';

/// Nhập bằng giọng nói: điện thoại có thể ghi số bằng chữ, server đổi sang chữ số trước khi đọc câu.
void main() {
  int? amountOf(String s) {
    final a = findAmounts(spokenNumbersToDigits(s));
    return a.isEmpty ? null : a.first.amount;
  }

  test('số đọc bằng chữ trước đơn vị tiền', () {
    expect(amountOf('trà sữa hai mươi lăm nghìn'), 25000);
    expect(amountOf('mua áo một trăm năm mươi nghìn'), 150000);
    expect(amountOf('một trăm linh năm nghìn'), 105000);
    expect(amountOf('ba mươi tư nghìn bánh mì'), 34000);
    expect(amountOf('hai mươi mốt ngàn'), 21000);
    expect(amountOf('mười lăm nghìn gửi xe'), 15000);
    expect(amountOf('năm chục nghìn'), 50000);
    expect(amountOf('bốn mươi nghìn đồng tiền mặt'), 40000);
  });

  test('triệu kèm phần lẻ và rưỡi', () {
    expect(spokenNumbersToDigits('hai triệu ba trăm nghìn tiền nhà'), '2 triệu 300 nghìn tiền nhà');
    expect(amountOf('hai triệu ba trăm nghìn tiền nhà'), 2300000);
    expect(amountOf('tiền điện một triệu hai'), 1200000);
    expect(amountOf('hai triệu rưỡi tiền nhà'), 2500000);
  });

  test('không đổi nhầm chữ thường ("năm nay", "ba mẹ", "từ") và giữ nguyên câu đã có chữ số', () {
    expect(spokenNumbersToDigits('năm nay ba mẹ cho năm trăm nghìn'), 'năm nay ba mẹ cho 500 nghìn');
    expect(spokenNumbersToDigits('từ hôm qua đến nay'), 'từ hôm qua đến nay');
    expect(spokenNumbersToDigits('Ăn phở 45.000đ, ví tiền mặt'), 'Ăn phở 45.000đ, ví tiền mặt');
    expect(spokenNumbersToDigits('mua ba cái bánh'), 'mua ba cái bánh');
  });
}
