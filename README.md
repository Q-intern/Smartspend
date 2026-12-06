# SmartSpend – mã nguồn

Ứng dụng quản lý và tối ưu chi tiêu cá nhân thông minh tích hợp AI.

| Thư mục | Nội dung | Công nghệ |
|---|---|---|
| `app/` | Ứng dụng di động | Flutter 3.38 trở lên + Dart, Provider, Dio |
| `server/` | API (máy chủ) | Dart + Shelf, PostgreSQL (thư viện `postgres`), JWT, bcrypt |
| `database/schema.sql` | Lược đồ CSDL (giống file trong thư mục `csdl/`) | PostgreSQL 15+ |
| `API.md` | Danh sách API | |

Phần bảo mật, quy tắc nghiệp vụ và luồng xử lý được làm theo tài liệu đặc tả `dac_ta_chuc_nang.docx` và `Dac_ta_use_case.docx`.

---

## 1. Cài đặt lần đầu

Server đã chạy sẵn trên cloud (xem [DEPLOY.md](DEPLOY.md)) và app mặc định gọi server đó. Nếu chỉ muốn chạy thử app thì làm mục 1.3 hoặc 1.4 là đủ, bỏ qua 1.1 và 1.2.

Cần cài trước:

- Flutter SDK **3.38 trở lên** (đã có Dart đi kèm). Nhóm đang dùng 3.47.2, nên cài cùng bản để thư viện khớp với `pubspec.lock`. Bản cũ hơn 3.38 sẽ báo lỗi ngay khi chạy `flutter pub get`.
- VS Code với extension Flutter, hoặc Android Studio với plugin Flutter.
- Android Studio, để có Android SDK và máy ảo. Có thể dùng điện thoại thật thay cho máy ảo.
- PostgreSQL 15 trở lên: **chỉ cần khi chạy server trên máy tính** (mục 1.1, 1.2).

### 1.1. Tạo cơ sở dữ liệu

```bash
# Tạo database rồi nạp lược đồ (dùng psql, hoặc mở file trong pgAdmin rồi bấm Execute)
createdb -U postgres smartspend
psql -U postgres -d smartspend -f database/schema.sql
```

### 1.2. Chạy server

```bash
cd server
copy .env.example .env        # macOS/Linux: cp .env.example .env
# Mở .env, sửa DB_PASSWORD cho đúng mật khẩu PostgreSQL trên máy
# và đặt JWT_SECRET là một chuỗi ngẫu nhiên dài tối thiểu 32 ký tự
dart pub get
dart run bin/server.dart
```

Khi chạy được, server in ra: `SmartSpend API chạy tại http://0.0.0.0:8080/api/v1`.

Tạo tài khoản demo có sẵn khoảng 6 tuần dữ liệu (mở một cửa sổ terminal khác, giữ server đang chạy):

```bash
cd server
dart run tool/seed_demo.dart          # tài khoản: demo@smartspend.vn / demo1234
```

### 1.3. Chạy app

```bash
cd app
flutter pub get
flutter run                                   # mặc định gọi server cloud (xem DEPLOY.md)
flutter run --dart-define=API_URL=http://10.0.2.2:8080/api/v1       # máy ảo Android gọi server trên máy tính
flutter run --dart-define=API_URL=http://192.168.1.10:8080/api/v1   # điện thoại thật gọi server trên máy tính
```

Địa chỉ server cloud mặc định nằm ở `app/lib/core/config.dart` (`cloudApiUrl`). Chỉ cần `--dart-define=API_URL=...` khi muốn thử với server chạy trên máy tính:

- `10.0.2.2` là địa chỉ máy tính khi nhìn từ máy ảo Android.
- `192.168.1.10` là IP máy tính trong mạng Wi-Fi. Xem bằng lệnh `ipconfig` trên Windows. Điện thoại và máy tính phải dùng cùng một mạng Wi-Fi, và Windows Firewall phải cho phép cổng 8080.

Bản debug được gọi server bằng HTTP. Bản phát hành bắt buộc dùng HTTPS (xem mục 4).

### 1.4. Chạy app bằng Android Studio

1. Cài plugin **Flutter** trong **Settings → Plugins** (plugin Dart tự cài theo). Chạy `flutter doctor` để kiểm tra mục Android đã có dấu tích.
2. Tạo máy ảo trong **Device Manager**. Nên chọn bản có biểu tượng **Google Play** để nhận được thông báo đẩy.
3. **File → Open** và chọn **thư mục `app`** (không mở thư mục gốc).
4. Bấm **Pub get** ở thanh thông báo phía trên (hoặc chạy `flutter pub get`).
5. Chọn máy ảo ở thanh công cụ rồi bấm **Run**. Lần build đầu mất khoảng 5–10 phút.

Nếu Gradle báo lỗi "different roots" (code ở ổ D, Flutter ở ổ C): `gradle.properties` đã có sẵn `kotlin.incremental=false`, chỉ cần chạy `flutter clean` rồi Run lại.

---

## 2. Kiểm thử

```bash
# Server: chạy server trước, sau đó chạy lệnh dưới (83 test).
# - test/api_test.dart: 45 ca kiểm thử API, gồm các ca bảo mật như IDOR, khóa đăng nhập, refresh token bị dùng lại,
#   tệp giả dạng ảnh, EXIF; PIN và khóa lũy tiến, quên PIN qua email mô phỏng, đồng ý chỉ-thêm, ví đa tiền tệ và chuyển tiền;
#   quên/đổi mật khẩu, đổi email/SĐT, tải bản sao dữ liệu và xóa tài khoản; hỏi AI về chi tiêu; AI đọc ảnh (chặn tệp lạ, báo khi chưa có AI).
# - test/spoken_number_test.dart: đổi số đọc bằng chữ của câu nói sang chữ số, không đổi nhầm "năm nay", "ba mẹ".
# - test/scan_test.dart: kiểm tra kết quả AI đọc ảnh (tổng lệch, khoản thiếu tiền, ảnh không phải giao dịch) và gửi ảnh kèm yêu cầu Gemini.
# - test/gemini_relay_test.dart: Google chặn theo vị trí máy chủ thì gọi Gemini qua Apps Script (giả lập).
# - test/chat_intent_test.dart: hiểu câu hỏi theo quy tắc, loại bỏ kết quả AI lạ, tính kỳ so sánh (không cần server).
# - test/pin_policy_test.dart: bảng thời gian khóa PIN lũy tiến, định dạng PIN, che email (không cần server).
# - test/client_ip_test.dart: cách lấy IP thật khi chạy sau Cloudflare/Render (không cần server).
# - test/alert_phrase_test.dart: kiểm tra câu cảnh báo do AI viết (không có số tiền, đúng tên, đúng ngày).
# - test/email_service_test.dart: gửi email qua Gmail Apps Script (giả lập), sai khóa bí mật hoặc lỗi mạng thì về hộp thư mô phỏng.
cd server
dart test

# App: 68 test đơn vị và giao diện (định dạng tiền, khóa PIN và mã hóa, xử lý ảnh, bàn phím PIN, đăng ký và đồng ý,
# luồng PIN, ô số liệu màn Trợ lý, ví và chuyển tiền, quên mật khẩu, đổi mật khẩu/email/SĐT, xóa tài khoản, màn hỏi AI, màn AI đọc ảnh và nhận ảnh chia sẻ, nhập bằng giọng nói, bàn phím số lớn có cộng trừ, vuốt để sửa/xóa, màn Trợ lý...)
cd app
flutter test
```

Lưu ý: khi chạy `dart test`, nên đặt `REGISTER_PER_IP_PER_HOUR=1000`, `LOGIN_PER_IP_PER_15MIN=1000` và `REQUESTS_PER_MINUTE=1000` trong `.env` rồi khởi động lại server, vì bộ test đăng ký và đăng nhập rất nhiều lần từ cùng một máy. Nếu để mặc định, chạy lại `dart test` trong vòng 15 phút sẽ có ca đăng nhập báo lỗi 429 (bị giới hạn), dù code không sai.

---

## 3. Các phần nhóm cần tự làm (không bắt buộc để demo)

App vẫn chạy đầy đủ khi chưa làm các bước dưới đây:

- **Chưa có Gemini key:** server dùng bộ phân tích dự phòng chạy ngay trên server. Bộ này hiểu được câu như "trưa nay ăn phở 50k, cà phê 25k" và vẫn tạo được thẻ gợi ý từ thống kê. Cảnh báo dự báo và chi bất thường dùng câu mẫu có sẵn thay vì câu do AI viết.
- **Chưa cấu hình Firebase:** cảnh báo vẫn xem được trong màn hình Cảnh báo, chỉ không có thông báo đẩy.

### 3.1. Bật AI thật (Gemini)

1. Vào https://aistudio.google.com và chọn **Get API key**.
2. Dán key vào file `server/.env`: `GEMINI_API_KEY=...`
3. Khởi động lại server. Màn hình Cài đặt của app sẽ hiện "Đã kết nối dịch vụ AI".

Lưu ý về gói miễn phí: Google có thể dùng dữ liệu của gói miễn phí để huấn luyện mô hình. Điều này trái với yêu cầu ở mục 6.1 của đặc tả ("chọn cấu hình không dùng dữ liệu để huấn luyện"). Vì vậy:

- Khi demo với gói miễn phí, chỉ dùng **dữ liệu mẫu**.
- Khi phát hành thật, phải dùng gói trả phí, vì gói này không dùng dữ liệu để huấn luyện.

Khi có key, AI được dùng cho 5 việc: đọc câu nhập (giới hạn `AI_PARSE_PER_DAY`), hiểu câu hỏi về chi tiêu (`AI_CHAT_PER_DAY`), đọc ảnh hóa đơn và ảnh chụp màn hình (`AI_SCAN_PER_DAY`, chỉ chạy khi có AI), phân tích gợi ý (`AI_ANALYZE_PER_DAY`) và viết câu cảnh báo dự báo/chi bất thường (`AI_PHRASE_PER_DAY`, hết lượt thì dùng câu mẫu).

Có thể đổi model bằng biến `GEMINI_MODEL`. Mặc định là `gemini-3.5-flash-lite` (dòng Flash-Lite: nhỏ, rẻ, gói miễn phí cho nhiều lượt hơn, đủ dùng cho các việc của app). Nếu Google đổi tên model, xem tên mới trong Google AI Studio hoặc tại https://ai.google.dev/gemini-api/docs/models.

### 3.2. Bật thông báo đẩy (Firebase Cloud Messaging)

Thông báo đẩy chỉ có trên **Android**. iPhone cần tài khoản Apple Developer trả phí để nhận thông báo đẩy, nên trên iPhone cảnh báo chỉ hiện trong màn hình Cảnh báo của app.

1. Tạo project tại https://console.firebase.google.com.
2. Thêm ứng dụng Android với package name `vn.smartspend.smartspend`, tải file `google-services.json` về và chép vào `app/android/app/`.
3. Trong thư mục `app/`, chạy `dart run tool/firebase_setup.dart`. Lệnh này đọc `google-services.json` và ghi lại file `lib/firebase_options.dart`.
4. Lấy khóa cho server:
   - Vào Firebase Console, chọn Project settings, rồi Service accounts, rồi **Generate new private key**.
   - Giữ file JSON ở ngoài thư mục dự án (ví dụ thư mục Downloads). **Không commit file này lên git.**
   - Server cloud: trên Render, vào **Environment**, thêm biến `FCM_SERVICE_ACCOUNT_JSON` và dán **toàn bộ nội dung** file JSON vào.
   - Server trên máy tính: ghi đường dẫn file vào `.env`, ví dụ `FCM_SERVICE_ACCOUNT=C:/Users/ten/Downloads/smartspend-firebase-adminsdk.json`.
5. Khởi động lại server. Log phải có dòng `Thông báo đẩy: bật`.

Khi app đang mở, Firebase không tự hiện thông báo trên Android nên app tự hiện thông báo hệ thống (cùng kênh "Cảnh báo chi tiêu"); bấm vào thông báo thì mở màn hình tương ứng.

### 3.3. Thử trên điện thoại thật

Một số tính năng cần lưu ý khi thử:

- **Camera kiểu Locket:** máy ảo có camera giả, chỉ thử được một phần.
- **Vân tay / Face ID:** chỉ chạy trên máy thật. Trên máy ảo, app dùng mã PIN.
- **Thông báo đẩy:** chỉ có trên Android (điện thoại thật, hoặc máy ảo có Google Play). iPhone không có thông báo đẩy vì cần tài khoản Apple Developer trả phí; cảnh báo vẫn hiện trong màn hình Cảnh báo.

---

## 4. Ghi chú khi triển khai thật

- **Bắt buộc dùng HTTPS.** Đặt server sau một reverse proxy có TLS, ví dụ Caddy: `caddy reverse-proxy --from api.tenmien.vn --to localhost:8080`. Khi build app, truyền `--dart-define=API_URL=https://api.tenmien.vn/api/v1`.
- Thư mục ảnh (`UPLOAD_DIR`) phải nằm ngoài thư mục web công khai. Ảnh chỉ tải được qua API có kiểm tra token.
- Không đưa các file sau lên git: `server/.env`, file service account Firebase, thư mục `server/storage/`, file cài đặt `.ipa` (đã khai báo sẵn trong `.gitignore`).
- Giới hạn tần suất hiện được đếm trong bộ nhớ, đủ cho một server. Nếu chạy nhiều server thì chuyển sang Redis.

---

## 5. Cấu trúc mã và đối chiếu với use case

### Server (`server/lib/src/`)

| Use case | File |
|---|---|
| UC01, UC02 Đăng ký, đăng nhập, phiên | `routes/auth_routes.dart`, `core/security.dart` |
| UC04 Ví | `routes/wallet_routes.dart` |
| UC05 Danh mục | `routes/category_routes.dart` |
| UC06, UC07, UC08 Giao dịch; UC06.1 Ảnh | `routes/transaction_routes.dart`, `services/storage_service.dart` |
| UC09 Ngân sách | `routes/budget_routes.dart`, `services/budget_service.dart` |
| UC10, UC13 Cảnh báo, dự báo, bất thường | `services/alert_service.dart`, `services/push_service.dart`, `routes/alert_routes.dart` |
| UC11, UC12 AI | `services/ai_service.dart`, `services/gemini_client.dart`, `services/vn_text.dart`, `routes/ai_routes.dart` |
| UC14 Báo cáo | `routes/report_routes.dart` |
| Bảo mật chung | `core/middleware.dart` (token, giới hạn tần suất, lỗi), `core/validate.dart` (kiểm tra, làm sạch dữ liệu) |

### App (`app/lib/`)

| Use case | File |
|---|---|
| UC01, UC02 | `screens/auth_screens.dart`, `state/session.dart`, `core/api_client.dart`, `core/token_store.dart` |
| UC03 Khóa app (PIN, sinh trắc học) | `screens/lock_screens.dart`, `core/vault.dart`, `core/secure_cache.dart` |
| UC04, UC05 | `screens/wallet_screens.dart`, `screens/category_screens.dart` |
| UC06, UC07, UC08 | `screens/tx_form_screen.dart`, `screens/transaction_screens.dart`, `widgets/tx_editor.dart` |
| UC06.1 Chụp ảnh kiểu Locket | `screens/camera_screen.dart`, `core/images.dart`, `widgets/secure_image.dart` |
| UC09, UC10 | `screens/budget_screens.dart`, `screens/alerts_screen.dart`, `core/push.dart` |
| UC11 Nhập bằng câu, giọng nói, "chụp trước, nhập sau" | `screens/ai_input_screen.dart`, `core/voice_input.dart`, `screens/camera_screen.dart` |
| UC12, UC13 | `screens/ai_screen.dart` |
| UC20 | `screens/assistant.dart` (ô nhập của màn Trợ lý), `screens/ai_chat_screen.dart`, `server/lib/src/services/chat_service.dart` |
| UC21 | `screens/scan_screen.dart`, `screens/camera_screen.dart` (chế độ quét), `core/share_inbox.dart` + `MainActivity.kt` (nhận ảnh chia sẻ), `server/lib/src/services/ai_service.dart` (`scan`) |
| UC14 | `screens/overview_screen.dart` (màn Trợ lý), `screens/assistant.dart`, `screens/report_screen.dart` (tab Báo cáo) |

### Quản lý trạng thái

App dùng **Provider** với ba lớp:

- `Session`: đăng nhập và khóa app.
- `AppData`: dữ liệu dùng chung.
- `ApiClient`: gọi API.

Nếu thầy yêu cầu Riverpod, chỉ cần đổi phần cung cấp trạng thái trong `main.dart` và các lệnh `context.watch`/`context.read`. Phần logic không phải sửa.

---

## 6. Đưa server lên cloud (chạy 24/7)

Xem hướng dẫn chi tiết trong [DEPLOY.md](DEPLOY.md): Supabase (CSDL + ảnh) + Render (server) + cron-job.org (giữ server thức).
