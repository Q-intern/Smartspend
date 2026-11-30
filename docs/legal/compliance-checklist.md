# Danh mục việc tuân thủ pháp lý ngoài mã nguồn (Compliance Checklist — A5)

> **Không phải tư vấn pháp lý.** Tài liệu nội bộ này tổng hợp các công việc quản trị, thủ tục hành chính, hợp đồng và vận hành mà chủ sở hữu / đơn vị vận hành ứng dụng **SmartSpend** cần thực hiện trước khi phát hành chính thức tại Việt Nam, dựa trên kiểm kê kỹ thuật thực tế tại `docs/legal/data-inventory.md`.

---

## 1. Xác định tư cách pháp lý và hoàn tất thông tin cấu hình (`legal_config.dart`)
- [ ] Xác định rõ chủ thể vận hành hợp pháp đứng tên cung cấp ứng dụng (doanh nghiệp hay hộ/cá nhân được phép cung cấp ứng dụng).
- [ ] Điền đầy đủ toàn bộ giá trị thật vào `app/lib/core/legal_config.dart` (tên đơn vị, loại hình & MST/ĐKKD, địa chỉ, email tiếp nhận yêu cầu dữ liệu/khiếu nại, số điện thoại liên hệ, đầu mối phụ trách bảo vệ dữ liệu cá nhân, ngày có hiệu lực chính thức).
- [ ] Chạy lệnh kiểm tra trước khi build bản phát hành:
  ```bash
  cd app
  dart run tool/check_legal_tokens.dart
  ```
  Đảm bảo lệnh trả về mã thoát `0` (không còn bất kỳ chuỗi `[CẦN ĐIỀN: ...]` nào).

## 2. Phân loại dữ liệu nhạy cảm, nhân sự bảo vệ dữ liệu & điều kiện miễn trừ
- [ ] Rà soát cùng luật sư theo Luật Bảo vệ dữ liệu cá nhân số 91/2025/QH15 và Nghị định số 356/2025/NĐ-CP:
  - Xác định dữ liệu thu chi/số dư tự nhập có bắt buộc áp dụng đầy đủ chế độ của dữ liệu cá nhân nhạy cảm hay không.
  - Kiểm tra xem bên vận hành có thuộc diện doanh nghiệp nhỏ, siêu nhỏ hoặc khởi nghiệp được miễn/giảm trừ tạm thời nghĩa vụ chỉ định bộ phận/nhân sự chuyên trách bảo vệ dữ liệu cá nhân hay không (lưu ý các ngoại lệ không được miễn nếu xử lý dữ liệu nhạy cảm hoặc quy mô lớn).
- [ ] Ban hành văn bản phân công chính thức nhân sự / đầu mối phụ trách bảo vệ dữ liệu cá nhân khớp với thông tin công bố trong Chính sách.

## 3. Hồ sơ đánh giá tác động xử lý dữ liệu & chuyển dữ liệu xuyên biên giới
Do cấu hình đám mây của SmartSpend sử dụng máy chủ **Render** (Hoa Kỳ/Singapore), **Supabase** (`ap-southeast-1` Singapore) và tùy chọn **Google Gemini API / Firebase Cloud Messaging** (ngoài Việt Nam):
- [ ] Lập và lưu giữ **Hồ sơ đánh giá tác động xử lý dữ liệu cá nhân (DPIA)**.
- [ ] Lập **Hồ sơ đánh giá tác động chuyển dữ liệu cá nhân xuyên biên giới (TIA)** và thực hiện thủ tục gửi tới Cơ quan chuyên trách bảo vệ dữ liệu cá nhân (Bộ Công an) đúng thời hạn luật định kể từ ngày bắt đầu xử lý/chuyển dữ liệu.
- [ ] Cập nhật hồ sơ khi có thay đổi nhà cung cấp đám mây hoặc mục đích xử lý mới.

## 4. Hợp đồng / Thỏa thuận xử lý dữ liệu (DPA) & cấu hình với từng nhà cung cấp bên thứ ba
Đối chiếu với bảng nhà cung cấp tại `docs/legal/data-inventory.md`:
- [ ] **Google Gemini API (`GEMINI_API_KEY`):**
  - **BẮT BUỘC trước khi phát hành thật:** Chuyển từ gói miễn phí (Free Tier) sang **gói trả phí (Paid Tier / Google Cloud Billing)** và kiểm tra điều khoản *Data Governance* để đảm bảo Google **không** sử dụng dữ liệu câu nhập/thống kê của người dùng vào mục đích huấn luyện mô hình hay đánh giá thủ công (như đã cảnh báo tại `README.md` mục 3.1).
- [ ] **Supabase (CSDL PostgreSQL & Storage):**
  - Ký kết/chấp thuận Phụ lục xử lý dữ liệu (DPA) của Supabase;
  - Bật `ROW LEVEL SECURITY` trên toàn bộ bảng `public` theo đúng `DEPLOY.md` mục 1.2 để chặn truy cập qua Data API công khai;
  - Kiểm tra bucket `attachments` ở chế độ **Private** (tắt Public);
  - Xác nhận rõ chu kỳ lưu giữ và tự động ghi đè bản sao lưu (Daily Backups / PITR) của gói Supabase đang dùng để đối chiếu với Mục 8 Chính sách.
- [ ] **Render (máy chủ API):**
  - Chấp thuận DPA của Render, xác nhận vùng đặt máy chủ cụ thể, kiểm tra thời hạn lưu log hệ thống và bảo mật các biến môi trường (`JWT_SECRET`, `SUPABASE_SERVICE_KEY`, `GEMINI_API_KEY`, `FCM_SERVICE_ACCOUNT_JSON`).
- [ ] **Firebase Cloud Messaging (Google LLC):**
  - Kiểm tra điều khoản bảo mật dữ liệu Firebase; giữ khóa `service-account.json` tuyệt đối ngoài kho mã nguồn.
- [ ] **Dịch vụ Email đặt lại mã PIN:**
  - Nếu chuyển từ chế độ mô phỏng học thuật sang gửi email thật khi phát hành (ví dụ Brevo `BREVO_API_KEY`): ký/chấp thuận DPA với nhà cung cấp email, xác thực tên miền gửi (`SPF/DKIM/DMARC`) và kiểm tra cập nhật tên nhà cung cấp email tại Mục 6 & Mục 7 Chính sách.

## 5. Quy trình ứng phó sự cố dữ liệu cá nhân (72 giờ)
- [ ] Xây dựng quy trình nội bộ phát hiện, cô lập sự cố (thu hồi khóa JWT/API key, khóa truy cập CSDL) và mẫu thông báo gửi Cơ quan chuyên trách bảo vệ dữ liệu cá nhân trong vòng **chậm nhất 72 giờ** kể từ khi phát hiện sự cố có nguy cơ gây tổn hại.
- [ ] Chuẩn bị sẵn mẫu thông báo khẩn cấp gửi tới người dùng trong trường hợp lộ hoặc mất thông tin xác thực tài khoản hoặc dữ liệu giao dịch tài chính cá nhân.

## 6. Quy trình tiếp nhận & thực hiện quyền của chủ thể dữ liệu đúng thời hạn
Vì hiện tại chức năng **Xuất bản sao dữ liệu** và **Xóa tài khoản vĩnh viễn** chưa tự động hóa hoàn toàn trong ứng dụng mà tiếp nhận qua email hỗ trợ:
- [ ] Thiết lập hộp thư `{{CONTACT_EMAIL}}` có người trực hàng ngày để gửi xác nhận tiếp nhận trong **02 ngày làm việc**.
- [ ] Xây dựng kịch bản kỹ thuật nội bộ có kiểm soát để:
  1. Xác minh người gửi yêu cầu đúng là chủ tài khoản;
  2. Trích xuất dữ liệu của `user_id` ra tệp JSON/CSV gửi trả bảo mật trong hạn **10 ngày**;
  3. Khi xóa tài khoản: liệt kê toàn bộ `storage_key` trong `transaction_attachments` của `user_id` để xóa sạch tệp ảnh vật lý trên Supabase Storage / `storage/attachments`, sau đó thực thi `DELETE FROM users WHERE id = @u` (kích hoạt `ON DELETE CASCADE` xóa sạch toàn bộ bảng liên quan) trong hạn **20 ngày**, và lưu biên bản hoàn tất xóa.
- [ ] *(Khuyến nghị kỹ thuật)* Xây dựng thêm API tự động `GET /me/export` và `DELETE /me` trong tương lai để giảm tải vận hành thủ công và đáp ứng yêu cầu chợ ứng dụng (xem mục 10).

## 7. Chính sách lưu trữ và dọn dẹp dữ liệu định kỳ
- [ ] Xác định thời hạn lưu giữ tối đa đối với các giao dịch đang ở trạng thái xóa mềm (`deleted_at IS NOT NULL`) hoặc tài khoản không hoạt động dài hạn (có gửi thông báo nhắc trước khi dọn dẹp).

## 8. Nghĩa vụ bảo vệ quyền lợi người tiêu dùng & hợp đồng theo mẫu
- [ ] Kiểm tra theo Luật Bảo vệ quyền lợi người tiêu dùng số 19/2023/QH15 và các văn bản hướng dẫn hiện hành (bao gồm quy định về danh mục sản phẩm, hàng hóa, dịch vụ phải đăng ký hợp đồng theo mẫu, điều kiện giao dịch chung như Thông tư 42/2025/TT-BCT và các sửa đổi nếu có) xem dịch vụ phần mềm tiện ích cá nhân của đơn vị có thuộc diện phải đăng ký trước khi áp dụng hay không.

## 9. Nghĩa vụ đối với hệ thống Trí tuệ nhân tạo (Luật số 134/2025/QH15)
- [ ] Phân loại mức độ rủi ro của tính năng AI hỗ trợ nhập liệu/gợi ý chi tiêu cá nhân theo hướng dẫn thi hành Luật Trí tuệ nhân tạo số 134/2025/QH15.
- [ ] Duy trì thông báo minh bạch khi người dùng tương tác với AI, kiểm soát đầu ra (không tự động ghi sổ khi người dùng chưa duyệt) và lưu nhật ký kiểm soát chất lượng cần thiết.

## 10. Yêu cầu bắt buộc của Apple App Store & Google Play Store khi phát hành công khai
- [ ] **Chức năng xóa tài khoản trực tiếp:** Cả Apple App Store (Guideline 5.1.1(v)) và Google Play Store (Account Deletion Policy) đều yêu cầu ứng dụng có chức năng tạo tài khoản phải cho phép người dùng **khởi tạo xóa tài khoản ngay trong ứng dụng** (và Google Play yêu cầu thêm một đường dẫn web bên ngoài ứng dụng để yêu cầu xóa tài khoản). Cần bổ sung tính năng tự xóa tài khoản trước khi nộp duyệt lên hai kho ứng dụng này.
- [ ] Khai báo bảng **Data Safety** (Google Play) và **App Privacy Nutrition Labels** (App Store) khớp 100% với `docs/legal/data-inventory.md` (họ tên, email, SĐT, thông tin tài chính tự nhập, ảnh hóa đơn).

## 11. Nếu chuyển sang thu phí trong tương lai
- [ ] Bổ sung thủ tục thông báo/đăng ký ứng dụng thương mại điện tử (nếu thuộc diện áp dụng), quy định hóa đơn điện tử, thuế, tích hợp cổng thanh toán tuân thủ quy định của Ngân hàng Nhà nước hoặc In-App Purchase của Apple/Google, và cập nhật lại Mục 7 *Điều khoản sử dụng* kèm thông báo trước tối thiểu 15 ngày.
