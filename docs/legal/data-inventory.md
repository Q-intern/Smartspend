# Kiểm kê dữ liệu thực tế của SmartSpend (Data Inventory — A1)

> Tài liệu kỹ thuật nội bộ (không hiển thị trực tiếp trong ứng dụng), được trích xuất trực tiếp từ mã nguồn `app/`, `server/`, `database/schema.sql`, `AndroidManifest.xml`, `DEPLOY.md` và `README.md` tại thời điểm **30/11/2026**. Mọi khẳng định trong *Điều khoản sử dụng* và *Chính sách chia sẻ và bảo vệ dữ liệu cá nhân* đều đối chiếu từ tài liệu này.

---

## 1. Danh mục dữ liệu ứng dụng thu thập và lưu trữ

| Nhóm dữ liệu | Trường cụ thể | Nguồn thu thập | Nơi lưu trên thiết bị | Nơi lưu trên máy chủ | Quốc gia máy chủ | Dạng lưu trữ |
|---|---|---|---|---|---|---|
| **1. Định danh & liên hệ** | `full_name` (họ tên), `email` (chữ thường), `phone` (SĐT di động VN chuẩn hóa `+84...`) | Người dùng nhập khi đăng ký / cập nhật hồ sơ (`PATCH /me`) | Bản đệm `SecureCache` mã hóa `AES-256-GCM` trong thư mục riêng ứng dụng (`secure_cache/`) | Bảng `users` (PostgreSQL) | Máy cục bộ khi phát triển; **Singapore (`ap-southeast-1`, AWS qua Supabase)** khi triển khai theo `DEPLOY.md` (hoặc vùng do chủ ứng dụng chọn) | Văn bản thuần trên CSDL máy chủ (kết nối TLS); mã hóa `AES-256-GCM` trên đĩa thiết bị |
| **2. Bảo mật & xác thực** | `password_hash` | Băm từ mật khẩu người dùng nhập | Không lưu trên thiết bị | Bảng `users.password_hash` | Như trên | Băm một chiều có muối `bcrypt` (`logRounds = 10`); mật khẩu thô không bao giờ lưu |
| **2. Bảo mật & xác thực** | `pin_hash`, bộ đếm khóa PIN (`pin_failed_count`, `pin_locked_until`, `pin_reset_required`) | Băm từ mã PIN 6 chữ số người dùng tạo | Băm `PBKDF2-HMAC-SHA256` (60.000 vòng trên di động / 20.000 trên web, muối 16 byte) + khóa bọc `AES-256-GCM` trong `FlutterSecureStorage` (iOS Keychain / Android Keystore) tách theo `u:<userId>:*` | Bảng `users.pin_hash` (`bcrypt`, `logRounds = 10`) và các cột đếm khóa trên PostgreSQL | Như trên | Chỉ lưu bản băm có muối; client không đọc được `pin_hash` trên máy chủ; mã PIN thô không lưu |
| **2. Bảo mật & xác thực** | Phiên đăng nhập (`refresh_token`, `access_token`, `pin_ticket`, `session_pin_verified`, `device_name`: `'Android'/'iPhone'/'Web'`) | Sinh tự động khi xác thực | `refresh_token` & cờ `session_pin_verified` (`SHA-256`) trong Keychain/Keystore; `access_token` chỉ giữ trong RAM | Bảng `refresh_tokens` chỉ lưu `token_hash` (`SHA-256`), `device_name`, hạn dùng | Như trên | Băm `SHA-256` trên CSDL; mã hóa phần cứng trong Keychain/Keystore trên máy |
| **2. Bảo mật & xác thực** | Mã đặt lại PIN qua email (`pin_reset_tokens`) | Sinh tự động khi chọn *"Quên mã PIN?"* | Không lưu trên thiết bị | Bảng `pin_reset_tokens` (`salt`, `code_hash` SHA-256, hạn 10 phút) | Như trên | Băm `SHA-256` có muối; mã 6 số thô không lưu CSDL |
| **2. Bảo mật & xác thực** | Xác thực sinh trắc học (vân tay / khuôn mặt) | Hệ điều hành thiết bị (`local_auth`) | Không thu thập mẫu sinh trắc học; chỉ lưu khóa mở nhanh cục bộ `bio_key` trong Keychain/Keystore khi người dùng bật | Không gửi lên máy chủ | Chỉ trên thiết bị người dùng | Dữ liệu sinh trắc học do hệ điều hành giữ độc quyền |
| **3. Dữ liệu tài chính cá nhân tự nhập** *(nhạy cảm)* | Ví (`wallets`: tên ví, loại `cash/bank/ewallet`, mã tiền tệ ISO 4217, số dư `BIGINT`, ghi chú, `include_in_total`, `is_archived`); tỷ giá (`currency_rates`); danh mục (`categories`); giao dịch thu/chi & chuyển tiền (`transactions`: số tiền, ví nguồn/đích, danh mục, `occurred_at`, `note`, `source`, `deleted_at`); ngân sách (`budgets`); cảnh báo (`alerts`) | Người dùng tự nhập tay, gõ câu nhanh, hoặc xác nhận bản nháp AI *(Ứng dụng KHÔNG liên kết ngân hàng, KHÔNG thu số thẻ/CVV/mã OTP ngân hàng)* | Bản đệm ngoại tuyến `SecureCache` mã hóa `AES-256-GCM` (xóa sạch khi đăng xuất) | Các bảng `wallets`, `currency_rates`, `categories`, `transactions`, `budgets`, `budget_categories`, `alerts` trên PostgreSQL | Như trên | Văn bản/số nguyên `BIGINT` trên PostgreSQL (phân tách theo `user_id` + khóa ngoại kép); mã hóa `AES-256-GCM` ở bộ đệm thiết bị |
| **4. Ảnh hóa đơn đính kèm** | Ảnh JPEG đính kèm giao dịch (tối đa 3 ảnh/giao dịch, ≤ 5 MB đầu vào) | Người dùng chủ động chụp qua `CameraScreen` hoặc chọn từ thư viện ảnh | Bộ nhớ RAM tạm `SecureImage` khi xem (xóa khi đăng xuất) | Kho tệp riêng tư: `server/storage/attachments` (local) hoặc bucket riêng tư `attachments` trên **Supabase Storage**; bảng `transaction_attachments` chỉ lưu `storage_key`, `mime_type`, `size_bytes` | Singapore (`ap-southeast-1`, AWS qua Supabase) hoặc máy chủ do bên vận hành đặt | Đã thu nhỏ cạnh dài ≤ 1600px, nén lại JPEG và **xóa toàn bộ siêu dữ liệu EXIF/GPS** cả trên thiết bị (`app/lib/core/images.dart`) lẫn trên máy chủ (`transaction_routes.dart`) |
| **5. Nội dung xử lý AI** | Câu văn bản nhập nhanh (≤ 300 ký tự) + danh sách tên danh mục/ví; thống kê tổng hợp chi tiêu theo danh mục/thứ; thẻ gợi ý (`ai_insights`) và bộ đếm lượt (`ai_usage`) | Người dùng nhập câu tại *"Nhập nhanh bằng AI"* / *"Chụp trước nhập sau"* hoặc bấm *"Phân tích ngay"* | Bản đệm `SecureCache` (nếu có) | Bảng `ai_insights`, `ai_usage` trên PostgreSQL; nếu người dùng **đã bật đồng ý AI bên thứ ba**, dữ liệu tối thiểu được gửi qua HTTPS tới Google Gemini API | PostgreSQL (Singapore) & **Google Gemini API (Hoa Kỳ / hạ tầng toàn cầu của Google — ngoài Việt Nam)** | JSON qua TLS; không gửi họ tên, email, SĐT hay số dư ví sang Gemini |
| **6. Dữ liệu kỹ thuật & nhật ký** | Địa chỉ IP kết nối (`clientIp`), nhật ký HTTP (`accessLog`), nhật ký thay đổi trường (`audit_logs`: chỉ lưu tên cột thay đổi, không lưu giá trị tiền) | Tự động khi gọi API | Không lưu | IP chỉ giữ tạm trong **RAM (`RateLimiter`)** tối đa 15–60 phút để chống dò mật khẩu/tạo tài khoản ồ ạt (không ghi xuống CSDL); `audit_logs` lưu trong PostgreSQL; `accessLog` xuất ra stdout tiến trình (không ghi query string) | Máy chủ Render (ngoài Việt Nam — Hoa Kỳ / Singapore tùy vùng cấu hình) | Tạm thời trong RAM (IP) / bảng `audit_logs` |
| **7. Bằng chứng đồng ý** | `user_id`, `purpose`, `granted`, `recorded_at` (UTC), `legal_version`, `doc_sha256`, `app_version`, `locale`, `source`; kèm `terms_accepted_at`, `terms_version`, `age_verified_at`, `min_age_confirmed` | Khi người dùng tích đồng ý lúc đăng ký, tại cổng đồng ý, hộp thoại AI hoặc Cài đặt | Không lưu cố định | Bảng chỉ-thêm `user_consents` (có trigger chặn `UPDATE`) + bảng `users` / `user_settings` | Như mục 1 | Bản ghi chỉ-thêm trên PostgreSQL (không lưu địa chỉ IP) |

---

## 2. Danh sách toàn bộ SDK và dịch vụ bên thứ ba nhận dữ liệu

| STT | Dịch vụ / SDK | Đơn vị vận hành & Vai trò | Phân loại bắt buộc / tùy chọn | Dữ liệu gửi đi | Mục đích | Quốc gia / Chuyển dữ liệu xuyên biên giới |
|---|---|---|---|---|---|---|
| 1 | **Render** (`smartspend-api-*.onrender.com`) | Render Services, Inc. — Bên xử lý dữ liệu (hạ tầng chạy máy chủ API) | **Cần thiết để cung cấp dịch vụ** (khi dùng bản đám mây) | Các yêu cầu HTTPS API giữa ứng dụng và máy chủ, địa chỉ IP kết nối | Vận hành máy chủ ứng dụng SmartSpend API | **Ngoài Việt Nam** (Hoa Kỳ hoặc Singapore tùy cấu hình dịch vụ Render — *chủ ứng dụng cần xác nhận vùng cụ thể*) |
| 2 | **Supabase PostgreSQL & Supabase Storage** | Supabase, Inc. (trên hạ tầng AWS) — Bên xử lý dữ liệu (CSDL & lưu trữ ảnh riêng tư) | **Cần thiết để cung cấp dịch vụ** (khi dùng bản đám mây) | Toàn bộ bản ghi CSDL của người dùng và tệp ảnh JPEG hóa đơn đã xóa EXIF | Lưu trữ dữ liệu tài khoản, thu chi, ngân sách, bằng chứng đồng ý và ảnh đính kèm | **Ngoài Việt Nam** (`ap-southeast-1` — Singapore theo `DEPLOY.md`, hoặc vùng chủ ứng dụng cấu hình) |
| 3 | **Google Gemini API** (`generativelanguage.googleapis.com`) | Google LLC — Nhà cung cấp dịch vụ AI xử lý theo yêu cầu | **TÙY CHỌN (mặc định TẮT — `ai_third_party_enabled = false`)** | (a) Câu văn bản nhập nhanh + tên danh mục/tên ví; (b) Số liệu tổng hợp chi tiêu theo danh mục/ngày trong tuần (không kèm họ tên/email/SĐT/ghi chú giao dịch); (c) Dữ kiện không chứa số tiền để viết câu cảnh báo | Trích xuất nháp giao dịch từ ngôn ngữ tự nhiên, sinh thẻ gợi ý tiết kiệm, diễn đạt câu cảnh báo | **Ngoài Việt Nam** (Hoa Kỳ / hạ tầng đám mây toàn cầu của Google). *Lưu ý: khi tắt đồng ý, server tự chạy bộ quy tắc nội bộ, không gọi Google Gemini.* |
| 4 | **Firebase Cloud Messaging (FCM)** (`firebase_core`, `firebase_messaging`, `fcm.googleapis.com`) | Google LLC — Nhà cung cấp dịch vụ thông báo đẩy | **TÙY CHỌN (mặc định TẮT — `push_notifications_enabled = false`)** | Mã nhận thông báo của thiết bị (`push_token`), nền tảng (`android`/`ios`), tiêu đề & nội dung cảnh báo (đã lọc bỏ số tiền cụ thể), mã `alert_id` / `budget_id` | Gửi thông báo đẩy cảnh báo ngân sách/chi bất thường về thiết bị Android | **Ngoài Việt Nam** (Hoa Kỳ / hạ tầng toàn cầu của Google). *Chưa bật đồng ý thì ứng dụng không khởi tạo Firebase SDK.* |
| 5 | **Dịch vụ Email đặt lại PIN** (`EmailService`: mặc định mô phỏng nội bộ; tùy chọn Brevo `api.brevo.com`) | Mặc định: **Nội bộ trên máy chủ (0 bên thứ ba)**. Nếu bật `BREVO_API_KEY`: Brevo (Sendinblue SAS) — Bên xử lý gửi email giao dịch | Chỉ kích hoạt khi người dùng chủ động bấm *"Quên mã PIN?"* | Địa chỉ `email` đăng ký và mã xác minh 6 chữ số có hạn 10 phút | Xác minh chủ tài khoản để đặt lại mã PIN | Mặc định không ra bên thứ ba; nếu cấu hình Brevo: **Ngoài Việt Nam** (Liên minh Châu Âu / Pháp) |
| 6 | **SDK Quảng cáo / Phân tích / Theo dõi / Crash Reporting** | **Không sử dụng** | Không có | Không gửi bất kỳ dữ liệu nào | — | Không có (phông chữ `BeVietnamPro`, `Lexend` cũng đóng gói sẵn trong app, không gọi mạng ngoài) |

*(Ghi chú: `cron-job.org` trong `DEPLOY.md` chỉ gọi `GET /api/v1/health` không mang dữ liệu người dùng.)*

---

## 3. Quyền hệ thống thiết bị mà ứng dụng yêu cầu

1. **Truy cập mạng (`INTERNET`)**: gọi API HTTPS tới máy chủ SmartSpend.
2. **Máy ảnh (`CAMERA`, không bắt buộc phần cứng, tắt thu âm `enableAudio: false`)**: chỉ hỏi quyền khi người dùng bấm mở màn hình chụp ảnh hóa đơn (`CameraScreen`).
3. **Chọn ảnh từ thư viện (`image_picker`)**: người dùng chủ động chọn ảnh chứng từ gắn vào giao dịch.
4. **Sinh trắc học (`USE_BIOMETRIC` / Face ID qua `local_auth`)**: tùy chọn để mở khóa nhanh màn hình khóa sau khi đã đăng nhập thành công bằng mật khẩu + mã PIN.
5. **Thông báo (`POST_NOTIFICATIONS` trên Android 13+)**: chỉ hỏi khi người dùng chủ động bật công tắc nhận thông báo đẩy trong mục *Quyền riêng tư và dữ liệu*.

---

## 4. Hành vi lưu trữ và xóa dữ liệu thực tế trong mã nguồn

- **Xóa một giao dịch (`DELETE /transactions/:id` hoặc xóa hàng loạt):** thực hiện **xóa mềm** (`deleted_at = now()`) để hỗ trợ hoàn tác (`POST /transactions/:id/restore`) và bảo toàn đối soát lịch sử. Giao dịch đã xóa mềm không còn xuất hiện trong danh sách hay báo cáo, nhưng bản ghi vẫn còn trong CSDL cho tới khi xóa hẳn tài khoản.
- **Xóa ảnh đính kèm (`DELETE /attachments/:id`):** **xóa cứng** cả dòng trong bảng `transaction_attachments` và tệp vật lý trong `storage/attachments` hoặc bucket Supabase Storage.
- **Đăng xuất (`POST /auth/logout`):** thu hồi chuỗi `refresh_token` trên máy chủ, xóa `push_token` hiện tại khỏi `device_tokens`, xóa toàn bộ token phiên trong Keychain/Keystore và xóa sạch thư mục bộ nhớ đệm mã hóa `secure_cache/` trên thiết bị.
- **Xóa tài khoản & Xuất dữ liệu toàn bộ:**
  - **Hiện trạng mã nguồn:** Chưa có nút tự động xóa tài khoản tức thì hay tự động xuất tệp CSV/JSON trong ứng dụng.
  - **Khả năng kỹ thuật ở tầng CSDL:** Toàn bộ 15 bảng dữ liệu con trong `database/schema.sql` đều có `REFERENCES users(id) ON DELETE CASCADE`, nên khi quản trị viên thực hiện quy trình xóa tài khoản (xóa các tệp ảnh theo `storage_key` của người dùng rồi xóa dòng trong `users`), toàn bộ dữ liệu giao dịch, ví, ngân sách, cảnh báo, lịch sử AI và đồng ý trên CSDL chính được xóa theo.
  - **Bản sao lưu (Backup) & Log máy chủ:** Phụ thuộc thời hạn lưu bản sao lưu tự động của Supabase và thời hạn lưu log tiến trình của Render (*chưa xác định cụ thể trong code — đã đưa vào `docs/legal/compliance-checklist.md` để chủ ứng dụng xác nhận*).

---

## 5. Thu phí và quảng cáo

- **Thu phí:** Hiện tại ứng dụng được cung cấp **miễn phí**, không có cổng thanh toán, không thu thông tin thẻ thanh toán và không tự động gia hạn gói cước.
- **Quảng cáo & tiếp thị:** **Không có quảng cáo**, không gửi tin nhắn/thông báo tiếp thị thương mại, và không mua bán hay trao đổi dữ liệu cá nhân dưới mọi hình thức.

---

## 6. Chức năng thực hiện quyền của chủ thể dữ liệu hiện có

- **Thực hiện trực tiếp ngay trong ứng dụng:**
  - Xem thông tin tài khoản, phiên bản & thời điểm đã đồng ý điều khoản (`Cài đặt → Quyền riêng tư và dữ liệu`).
  - Chỉnh sửa họ tên (`PATCH /me`), đổi mã PIN (`POST /auth/pin/change`), thêm/sửa/lưu trữ/xóa ví, danh mục, giao dịch, ngân sách, xóa ảnh hóa đơn.
  - Cấp sự đồng ý hoặc rút lại sự đồng ý bất cứ lúc nào cho từng mục đích tùy chọn: **Xử lý bằng AI bên thứ ba (Google Gemini)** và **Thông báo đẩy (Firebase)** tại `Cài đặt → Quyền riêng tư và dữ liệu`.
- **Thực hiện thông qua kênh liên hệ email hỗ trợ (có nút soạn sẵn `mailto:` trong `Cài đặt → Quyền riêng tư và dữ liệu`):**
  - Yêu cầu cung cấp / trích xuất bản sao dữ liệu cá nhân.
  - Yêu cầu xóa tài khoản và toàn bộ dữ liệu cá nhân trên hệ thống máy chủ.
  - Yêu cầu hạn chế hoặc phản đối hoạt động xử lý dữ liệu, hoặc gửi khiếu nại.

---

*(Kiểm tra kết quả chạy test Phần B trước khi sang bước tiếp theo.)*
