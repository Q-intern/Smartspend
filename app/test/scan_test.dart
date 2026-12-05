import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:smartspend/core/api_client.dart';
import 'package:smartspend/core/legal_config.dart';
import 'package:smartspend/core/secure_cache.dart';
import 'package:smartspend/core/share_inbox.dart';
import 'package:smartspend/core/theme.dart';
import 'package:smartspend/core/token_store.dart';
import 'package:smartspend/core/vault.dart';
import 'package:smartspend/screens/ai_input_screen.dart';
import 'package:smartspend/screens/scan_screen.dart';
import 'package:smartspend/state/app_data.dart';

/// API giả cho UC21 "AI đọc ảnh hóa đơn, ảnh chụp màn hình".
class _FakeScanApi extends ApiClient {
  _FakeScanApi(super.tokens);
  final uploads = <String>[];
  Object? reply;

  @override
  Future<dynamic> uploadBytes(String path, Uint8List bytes) async {
    uploads.add(path);
    final r = reply;
    if (r is ApiException) throw r;
    return r;
  }
}

void main() {
  late _FakeScanApi api;
  late AppData data;
  final jpeg = Uint8List.fromList(img.encodeJpg(img.Image(width: 30, height: 40)));

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    api = _FakeScanApi(TokenStore());
    data = AppData(api, SecureCache(Vault(iterations: 1000)));
  });

  /// Đã đồng ý AI theo đúng nội dung hiện hành (có nhắc tới ảnh).
  void agreed([String? sha]) {
    data.applyLocalSetting('ai_third_party_enabled', true);
    data.me = {
      'consents': {
        'third_party_ai': {'granted': true, 'doc_sha256': sha ?? LegalConfig.aiConsentDocSha256}
      }
    };
  }

  Future<void> open(WidgetTester tester, {bool settle = true}) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppData>.value(value: data),
        Provider<ApiClient>.value(value: api),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.light), home: ScanImageScreen(image: jpeg, prepared: true)),
    ));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // Vòng quay "đang đọc" chạy liên tục khi chờ hộp thoại đồng ý, nên chỉ đẩy vài khung hình.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
  }

  testWidgets('Đọc được hóa đơn: mở màn xem trước kèm tên cửa hàng, tổng tiền và cảnh báo', (tester) async {
    agreed();
    api.reply = {
      'engine': 'gemini',
      'kind': 'receipt',
      'merchant': 'WinMart',
      'total': 350000,
      'items': [
        {'type': 'expense', 'amount': 200000, 'note': 'WinMart - Thịt, rau', 'missing': ['category_id', 'wallet_id']},
        {'type': 'expense', 'amount': 150000, 'note': 'WinMart - Nước rửa bát', 'missing': ['category_id', 'wallet_id']},
      ],
      'warnings': ['Tổng các khoản AI đọc được lệch với tổng trên ảnh.'],
      'remaining_today': 14,
    };
    await open(tester);
    expect(api.uploads, ['/ai/scan']);
    expect(find.byType(AiPreviewScreen), findsOneWidget);
    expect(find.text('WinMart · Tổng 350.000đ'), findsOneWidget);
    expect(find.textContaining('lệch với tổng trên ảnh'), findsOneWidget);
    expect(find.text('Xem trước (2)'), findsOneWidget);
  });

  testWidgets('Máy chủ chưa có AI: báo lỗi, cho thử lại hoặc nhập tay', (tester) async {
    agreed();
    api.reply = ApiException(503, 'ai_unavailable', 'Máy chủ chưa cấu hình AI nên chưa đọc được ảnh. Hãy nhập tay.');
    await open(tester);
    expect(find.textContaining('chưa cấu hình AI'), findsOneWidget);
    expect(find.text('Nhập tay'), findsOneWidget);
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(api.uploads.length, 2);
  });

  testWidgets('Chưa đồng ý AI bên thứ ba mà bấm "Không dùng": không gửi ảnh đi', (tester) async {
    await open(tester, settle: false);
    expect(find.text('Đồng ý sử dụng AI bên thứ ba?'), findsOneWidget);
    await tester.tap(find.text('Không dùng'));
    await tester.pumpAndSettle();
    expect(api.uploads, isEmpty);
    expect(find.textContaining('Cần đồng ý dùng AI'), findsOneWidget);
  });

  testWidgets('Đã đồng ý AI theo nội dung cũ (chưa nhắc tới ảnh): hỏi lại một lần rồi mới gửi ảnh', (tester) async {
    agreed('ma_bam_noi_dung_cu');
    api.reply = ApiException(503, 'ai_unavailable', 'Máy chủ chưa cấu hình AI nên chưa đọc được ảnh. Hãy nhập tay.');
    await open(tester, settle: false);
    expect(find.text('Nội dung đồng ý AI đã cập nhật'), findsOneWidget);
    expect(api.uploads, isEmpty);
  });

  test('Ảnh chia sẻ tới khi chưa có màn hình nghe (đang khóa PIN) được giữ lại đến lúc gắn', () async {
    final got = <int>[];
    ShareInbox.instance.debugReceive(Uint8List.fromList([1, 2, 3]));
    void listener(Uint8List b) => got.addAll(b);
    await ShareInbox.instance.attach(listener);
    expect(got, [1, 2, 3]);
    ShareInbox.instance.debugReceive(Uint8List.fromList([4]));
    expect(got, [1, 2, 3, 4]);
    ShareInbox.instance.detach(listener);
  });
}
