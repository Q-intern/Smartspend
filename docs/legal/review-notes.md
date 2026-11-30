# Ghi chú rà soát dành cho Luật sư (Review Notes — A2)

> Tài liệu nội bộ phục vụ thẩm định pháp lý trước khi phát hành chính thức. Các điểm dưới đây **không** hiển thị trong văn bản dành cho người dùng cuối.

---

## Các điểm cần luật sư kiểm tra và xác nhận

1. **Phạm vi dữ liệu cá nhân nhạy cảm đối với số liệu thu chi tự nhập:**
   - Theo Nghị định số 356/2025/NĐ-CP hướng dẫn Luật Bảo vệ dữ liệu cá nhân số 91/2025/QH15, thông tin tài khoản/thẻ ngân hàng và lịch sử giao dịch tài chính thuộc danh mục dữ liệu cá nhân nhạy cảm.
   - Trong SmartSpend, ứng dụng **không** kết nối ngân hàng và **không** thu số thẻ/số tài khoản ngân hàng, mà chỉ lưu các con số thu chi, tên ví và ảnh hóa đơn do người dùng tự nhập tay.
   - Bản dự thảo hiện đang chọn hướng **thận trọng cao nhất**: thông báo rõ tại Mục 3 *Chính sách chia sẻ và bảo vệ dữ liệu cá nhân* và khung *Trước khi đồng ý* rằng dữ liệu này có thể được xem là dữ liệu cá nhân nhạy cảm và áp dụng biện pháp bảo mật nâng cao. Đề nghị luật sư xác nhận cách diễn đạt này phù hợp với mô hình vận hành chính thức của chủ ứng dụng.

2. **Đối chiếu bảng thời hạn giải quyết yêu cầu của chủ thể dữ liệu (Mục 11 Chính sách):**
   - Đề nghị luật sư đối chiếu trực tiếp từng con số thời hạn tại Mục 11 (phản hồi trong 02 ngày làm việc; rút đồng ý/hạn chế/phản đối: 15 ngày hoặc 20 ngày khi phối hợp; xem/chỉnh sửa/cung cấp: 10 ngày hoặc 15 ngày khi phối hợp; xóa dữ liệu: 20 ngày hoặc 30 ngày khi phối hợp; gia hạn tối đa 01 lần) với bản văn chính thức của Nghị định số 356/2025/NĐ-CP và năng lực nhân sự vận hành thực tế để đảm bảo thực hiện đúng cam kết.

3. **Xác nhận quốc gia đặt máy chủ thực tế khi phát hành (Mục 6 & Mục 7 Chính sách):**
   - Bản dự thảo đang mô tả dựa trên cấu hình triển khai chuẩn tại `DEPLOY.md` (Supabase tại Singapore `ap-southeast-1`, Render tại Hoa Kỳ/Singapore, Google LLC tại Hoa Kỳ/hạ tầng toàn cầu, dịch vụ email đặt lại PIN mặc định nội bộ hoặc Brevo tại Liên minh Châu Âu).
   - Trước khi phát hành, đề nghị đối chiếu lại vùng máy chủ thực tế trên tài khoản sản xuất (Production) của bên vận hành và cập nhật chính xác tên quốc gia/vùng lãnh thổ.

4. **Phương thức xác minh độ tuổi từ đủ 16 tuổi trở lên (Mục 13 Chính sách & Mục 2 Điều khoản):**
   - Hiện tại ứng dụng áp dụng hộp kiểm xác nhận bắt buộc riêng biệt (*"Tôi xác nhận mình từ đủ 16 tuổi trở lên"*) kèm lưu bằng chứng đồng ý chỉ-thêm trên máy chủ.
   - Đề nghị luật sư đánh giá với quy mô và đối tượng người dùng mục tiêu khi thương mại hóa xem cơ chế tự khai báo xác nhận này đã đủ hay cần bổ sung bước xác minh ngày sinh/định danh mạnh hơn theo Nghị định số 356/2025/NĐ-CP và Nghị định số 330/2026/NĐ-CP.

5. **Tư cách chủ thể cung cấp dịch vụ và nghĩa vụ đăng ký điều kiện giao dịch chung:**
   - Sau khi chủ ứng dụng điền đầy đủ các trường `[CẦN ĐIỀN: ...]` trong `app/lib/core/legal_config.dart` (cá nhân kinh doanh hay pháp nhân doanh nghiệp), luật sư cần rà lại thuật ngữ chủ thể và kiểm tra xem sản phẩm có thuộc danh mục ngành nghề phải đăng ký hợp đồng theo mẫu / điều kiện giao dịch chung hay thông báo ứng dụng thương mại điện tử hay không.
