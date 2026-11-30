import 'package:smartspend_server/src/core/security.dart';
import 'package:smartspend_server/src/services/email_service.dart';
import 'package:test/test.dart';

void main() {
  test('B4: Bảng thời gian khóa lũy tiến chống dò mã PIN (30s -> 1p -> 5p -> 15p -> 1h -> buộc Quên PIN ở lần 10)', () {
    for (var i = 0; i <= 4; i++) {
      expect(pinLockDurationSeconds(i), 0, reason: 'Dưới 5 lần chưa khóa');
    }
    expect(pinLockDurationSeconds(5), 30);
    expect(pinLockDurationSeconds(6), 60);
    expect(pinLockDurationSeconds(7), 300);
    expect(pinLockDurationSeconds(8), 900);
    expect(pinLockDurationSeconds(9), 3600);
    expect(pinLockDurationSeconds(10), -1);
    expect(pinLockDurationSeconds(15), -1);
  });

  test('Kiểm tra định dạng PIN 6 số, so sánh hằng thời gian và che địa chỉ email', () {
    expect(pinProblem('246810'), isNull);
    expect(pinProblem('12345'), isNotNull, reason: 'Thiếu chữ số');
    expect(pinProblem('123456'), isNotNull, reason: 'Chuỗi tăng dần dễ đoán');
    expect(pinProblem('987654'), isNotNull, reason: 'Chuỗi giảm dần dễ đoán');
    expect(pinProblem('888888'), isNotNull, reason: 'Lặp một số');

    expect(constEqString('abcdef', 'abcdef'), true);
    expect(constEqString('abcdef', 'abcdeg'), false);
    expect(constEqString('abcdef', 'abc'), false);

    expect(EmailService.maskEmail('quy@example.com'), 'q**y@example.com');
  });
}
