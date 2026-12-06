# Chính sách chia sẻ và bảo vệ dữ liệu cá nhân

Phiên bản {{LEGAL_VERSION}} · Có hiệu lực từ {{LEGAL_EFFECTIVE_DATE}}

> **Tóm tắt nhanh:**
> - Chúng tôi xử lý họ tên, email, số điện thoại và dữ liệu thu chi, ví, ngân sách, ảnh hóa đơn bạn tự nhập để vận hành SmartSpend.
> - Dữ liệu giao dịch tài chính cá nhân có thể là **dữ liệu cá nhân nhạy cảm** và được chúng tôi bảo vệ ở mức cao hơn.
> - Mật khẩu và mã PIN 6 chữ số chỉ được lưu dưới dạng **bản băm có muối**, không lưu dạng văn bản thuần.
> - Hạ tầng máy chủ và cơ sở dữ liệu đám mây đặt tại nước ngoài (Render và Supabase tại Singapore/Hoa Kỳ).
> - Tính năng AI đám mây (Google Gemini) và thông báo đẩy (Firebase) là **tùy chọn, mặc định tắt**, chỉ chạy khi bạn đồng ý riêng.
> - Chúng tôi **không bán dữ liệu cá nhân** và không hiển thị quảng cáo.
> - Bạn có quyền xem, sửa, yêu cầu cung cấp, xóa dữ liệu và rút lại sự đồng ý bất cứ lúc nào tại mục Cài đặt hoặc qua {{CONTACT_EMAIL}}.

## 1. Bên kiểm soát dữ liệu và đầu mối liên hệ

Trong chính sách này, **chúng tôi** đóng vai trò là *bên kiểm soát và xử lý dữ liệu cá nhân* (tức tổ chức hoặc cá nhân quyết định mục đích, phương tiện và trực tiếp thực hiện việc xử lý dữ liệu của bạn), còn **bạn** là *chủ thể dữ liệu* (người dùng được dữ liệu cá nhân phản ánh).

- **Tên bên vận hành:** {{OPERATOR_NAME}}
- **Loại hình và mã số (MST/ĐKKD):** {{OPERATOR_LEGAL_ID}}
- **Địa chỉ liên hệ:** {{OPERATOR_ADDRESS}}
- **Điện thoại liên hệ:** {{CONTACT_PHONE}}
- **Email tiếp nhận yêu cầu về dữ liệu cá nhân và khiếu nại:** {{CONTACT_EMAIL}}
- **Đầu mối / nhân sự phụ trách bảo vệ dữ liệu cá nhân:** {{DPO_CONTACT}}

## 2. Phạm vi và căn cứ pháp lý

Chính sách này áp dụng cho toàn bộ hoạt động thu thập, lưu trữ, sử dụng, truyền đưa và xóa dữ liệu cá nhân khi bạn sử dụng ứng dụng di động và dịch vụ máy chủ **SmartSpend**.

Chính sách được xây dựng trên cơ sở các văn bản pháp luật Việt Nam hiện hành:
- Luật Bảo vệ dữ liệu cá nhân số 91/2025/QH15;
- Nghị định số 356/2025/NĐ-CP quy định chi tiết một số điều và biện pháp thi hành Luật Bảo vệ dữ liệu cá nhân;
- Nghị định số 330/2026/NĐ-CP quy định về xử phạt vi phạm hành chính trong lĩnh vực an ninh mạng và bảo vệ dữ liệu cá nhân;
- Luật Bảo vệ quyền lợi người tiêu dùng số 19/2023/QH15;
- Luật Trí tuệ nhân tạo số 134/2025/QH15;
- Luật Giao dịch điện tử số 20/2023/QH15;
- Bộ luật Dân sự năm 2015.

## 3. Dữ liệu chúng tôi xử lý

**Thông báo về dữ liệu cá nhân nhạy cảm:** Các thông tin về số dư ví, thu nhập, khoản chi tiêu, ngân sách và lịch sử giao dịch tài chính cá nhân do bạn nhập vào ứng dụng có thể thuộc nhóm **dữ liệu cá nhân nhạy cảm** theo pháp luật Việt Nam. Chúng tôi áp dụng các biện pháp bảo mật kỹ thuật nghiêm ngặt hơn đối với nhóm dữ liệu này (xác thực hai bước bằng mật khẩu và mã PIN, tách biệt dữ liệu theo tài khoản, xóa thông tin định vị trên ảnh hóa đơn và chặn chụp màn hình trên thiết bị hỗ trợ). SmartSpend **không** kết nối trực tiếp với tài khoản ngân hàng của bạn và **không** thu thập số thẻ ngân hàng, mã CVV hay mật khẩu ngân hàng.

| Nhóm dữ liệu | Chi tiết các trường dữ liệu | Dạng lưu trữ và nơi lưu |
|---|---|---|
| Định danh và liên hệ | Họ tên, địa chỉ email, số điện thoại di động Việt Nam | Lưu trên máy chủ cơ sở dữ liệu và bản đệm mã hóa AES-256 trên thiết bị |
| Bảo mật và xác thực | Mật khẩu, mã PIN 6 chữ số, mã phiên đăng nhập, bộ đếm số lần nhập sai, mã xác minh email (đặt lại PIN, đặt lại mật khẩu, đổi email) | Mật khẩu và mã PIN **chỉ lưu dưới dạng bản băm có muối** (bcrypt trên máy chủ; PBKDF2-HMAC-SHA256 trong Keychain/Keystore trên thiết bị), không bao giờ lưu văn bản thuần. Sinh trắc học do hệ điều hành thiết bị kiểm tra, chúng tôi không thu mẫu vân tay hay khuôn mặt |
| Dữ liệu tài chính tự nhập *(nhạy cảm)* | Tên ví, loại ví, đơn vị tiền tệ, tỷ giá, số dư ghi chép, danh mục, giao dịch thu/chi/chuyển tiền giữa các ví, thời gian giao dịch, ghi chú, hạn mức ngân sách, cảnh báo | Lưu trên cơ sở dữ liệu PostgreSQL gắn riêng với mã tài khoản của bạn; bản đệm ngoại tuyến trên máy được mã hóa bằng khóa dữ liệu cục bộ |
| Ảnh hóa đơn đính kèm | Tối đa 3 ảnh chứng từ cho mỗi giao dịch do bạn chụp hoặc chọn từ thư viện | Đã được thu nhỏ kích thước, chuyển sang định dạng JPEG và **tự động xóa toàn bộ siêu dữ liệu EXIF (bao gồm vị trí GPS)** trước khi lưu vào kho tệp riêng tư |
| Giọng nói khi nhập bằng giọng nói *(khi bạn bấm nút micro)* | Lời bạn nói được dịch vụ nhận dạng giọng nói có sẵn của điện thoại (Google trên Android, Apple trên iPhone) chuyển thành chữ; SmartSpend chỉ nhận lại câu chữ và xử lý như câu bạn gõ ở mục nhập nhanh | Ứng dụng **không ghi âm, không lưu và không tự gửi tệp âm thanh** lên máy chủ SmartSpend; việc xử lý giọng nói do nhà cung cấp hệ điều hành thực hiện theo chính sách riêng của họ (có thể xử lý trên máy chủ của họ) |
| Nội dung gửi cho AI *(khi bạn bật tùy chọn)* | Câu văn bản bạn gõ ở mục nhập nhanh hoặc câu hỏi ở mục "Hỏi AI về chi tiêu" (tối đa 300 ký tự) kèm danh sách tên danh mục/tên ví; ảnh hóa đơn hoặc ảnh chụp màn hình bạn chọn ở mục "Quét hóa đơn, ảnh chụp màn hình" (đã thu nhỏ, mã hóa lại và xóa thông tin vị trí chụp; máy chủ không lưu ảnh này, ảnh chỉ được đính kèm khi bạn lưu giao dịch); hoặc số liệu tổng hợp chi tiêu theo danh mục (không kèm họ tên, email, SĐT hay số dư ví) | Truyền qua kết nối mã hóa TLS tới dịch vụ AI khi bạn đã đồng ý riêng; thẻ gợi ý kết quả lưu trong cơ sở dữ liệu tài khoản |
| Dữ liệu kỹ thuật | Loại nền tảng thiết bị (`Android`/`iPhone`/`Web`), địa chỉ IP kết nối, nhật ký thay đổi trường dữ liệu (chỉ lưu tên trường thay đổi, không lưu số tiền), mã nhận thông báo đẩy `push_token` *(khi bạn bật thông báo đẩy)* | Địa chỉ IP chỉ giữ tạm trong bộ nhớ RAM từ 15 đến 60 phút để chống dò mật khẩu, không ghi vào cơ sở dữ liệu |
| Bằng chứng đồng ý | Mã tài khoản, mục đích đồng ý, trạng thái đồng ý hoặc rút lại, thời điểm UTC, phiên bản văn bản, mã băm SHA-256 của văn bản đã hiển thị, phiên bản ứng dụng, ngôn ngữ, nguồn thao tác | Lưu trong bảng sổ cái chỉ-thêm (`user_consents`) trên máy chủ để đối chiếu nghĩa vụ pháp lý |

## 4. Mục đích xử lý dữ liệu

Chúng tôi xử lý dữ liệu theo từng mục đích cụ thể dưới đây và không gộp các mục đích tùy chọn vào điều kiện bắt buộc để tạo tài khoản:

| Mục đích xử lý | Dữ liệu sử dụng | Phân loại đồng ý |
|---|---|---|
| Tạo tài khoản, xác thực đăng nhập bằng mật khẩu kèm mã PIN, khôi phục mã PIN và mật khẩu qua email, đổi email/số điện thoại | Họ tên, email, số điện thoại, bản băm mật khẩu, bản băm mã PIN, mã xác minh email | Cần thiết để cung cấp dịch vụ |
| Ghi chép ví đa tiền tệ, giao dịch thu/chi, chuyển tiền nội bộ, theo dõi ngân sách, lập báo cáo và cảnh báo trong ứng dụng | Dữ liệu ví, danh mục, giao dịch, ngân sách, ảnh hóa đơn đã xóa EXIF | Cần thiết để cung cấp dịch vụ |
| Bảo vệ an toàn thông tin, chống dò mật khẩu, chống dò mã PIN và ngăn chặn truy cập trái phép | Địa chỉ IP tạm thời trong RAM, bộ đếm đăng nhập/nhập PIN sai, mã phiên | Cần thiết để cung cấp dịch vụ |
| Lưu trữ bằng chứng đồng ý, xác nhận độ tuổi và giải quyết yêu cầu, khiếu nại của bạn | Bản ghi bằng chứng đồng ý, thông tin liên hệ của bạn | Cần thiết để cung cấp dịch vụ |
| Trích xuất bản nháp giao dịch từ câu tự nhiên hoặc từ ảnh hóa đơn/ảnh chụp màn hình, hiểu câu hỏi về chi tiêu và sinh gợi ý chi tiêu thông qua dịch vụ AI đám mây bên thứ ba (Google Gemini) | Câu nhập nhanh hoặc câu hỏi kèm tên danh mục/tên ví; ảnh bạn chọn cho AI đọc (con số trong câu trả lời do máy chủ tự tính, không do AI đưa ra); bảng tổng hợp chi tiêu ẩn danh theo danh mục | Tùy chọn, chỉ khi bạn đồng ý riêng |
| Gửi thông báo đẩy cảnh báo ngân sách về màn hình thiết bị thông qua Firebase Cloud Messaging | Mã thiết bị `push_token`, nền tảng hệ điều hành, tiêu đề cảnh báo không chứa số tiền | Tùy chọn, chỉ khi bạn đồng ý riêng |

## 5. Cách thức xử lý dữ liệu

1. **Thu thập:** Dữ liệu do chính bạn trực tiếp nhập vào ứng dụng (khi đăng ký, tạo ví, ghi giao dịch, đính kèm ảnh hóa đơn) hoặc phát sinh từ thao tác bảo mật phiên của thiết bị.
2. **Lưu trữ và đồng bộ:** Dữ liệu được truyền qua giao thức HTTPS (TLS) ở bản phát hành lên máy chủ SmartSpend và lưu trong cơ sở dữ liệu phân tách theo từng tài khoản. Trên thiết bị của bạn, bộ nhớ đệm ngoại tuyến được mã hóa bằng thuật toán `AES-256-GCM`.
3. **Xử lý tự động có sự kiểm soát của con người:** Khi bạn sử dụng tính năng *"Nhập nhanh bằng AI"* hoặc *"Chụp trước, nhập sau"*, hệ thống AI (hoặc bộ quy tắc nội bộ khi bạn tắt AI đám mây) chỉ tạo ra **bản xem trước**. Không giao dịch nào được ghi vào sổ nếu bạn chưa kiểm tra và bấm xác nhận lưu.
4. **Xóa và hủy:** Thực hiện theo quy tắc nêu tại Mục 8 của Chính sách này.

## 6. Chia sẻ dữ liệu và bên nhận dữ liệu

Trong mục này, *bên xử lý dữ liệu* là đơn vị cung cấp hạ tầng kỹ thuật xử lý dữ liệu thay mặt chúng tôi theo cấu hình của hệ thống; *bên thứ ba* là tổ chức độc lập khác ngoài chúng tôi và bạn.

**Chúng tôi tuyệt đối không mua bán dữ liệu cá nhân của bạn dưới bất kỳ hình thức nào.** Chúng tôi chỉ chuyển giao dữ liệu trong phạm vi tối thiểu cho các đơn vị kỹ thuật sau đây để vận hành tính năng tương ứng:

| Đơn vị nhận dữ liệu | Vai trò | Dữ liệu tiếp nhận | Mục đích | Quốc gia đặt máy chủ |
|---|---|---|---|---|
| Render Services, Inc. (Render) | Bên xử lý hạ tầng máy chủ API | Lưu lượng yêu cầu HTTPS giữa ứng dụng và máy chủ API | Vận hành máy chủ ứng dụng SmartSpend | Ngoài Việt Nam (Hoa Kỳ / Singapore tùy vùng triển khai) |
| Supabase, Inc. (trên hạ tầng đám mây AWS) | Bên xử lý lưu trữ CSDL và kho ảnh riêng tư | Bản ghi cơ sở dữ liệu tài khoản, giao dịch đã phân tách và tệp ảnh hóa đơn JPEG đã xóa EXIF | Lưu trữ dữ liệu ứng dụng và ảnh chứng từ | Ngoài Việt Nam (Singapore — vùng Đông Nam Á) |
| Google LLC — Google Gemini API *(chỉ khi bạn bật đồng ý AI)* | Nhà cung cấp dịch vụ xử lý AI theo yêu cầu | Câu văn bản bạn gõ kèm tên danh mục/tên ví; ảnh hóa đơn/ảnh chụp màn hình bạn chọn (đã xóa vị trí chụp); số liệu thống kê tổng hợp không kèm tên/email/SĐT/số dư | Tạo bản nháp giao dịch và thẻ gợi ý chi tiêu | Ngoài Việt Nam (Hoa Kỳ / hạ tầng toàn cầu của Google) |
| Google LLC — Firebase Cloud Messaging *(chỉ khi bạn bật thông báo đẩy)* | Nhà cung cấp dịch vụ thông báo đẩy | Mã nhận thông báo `push_token`, loại hệ điều hành, tiêu đề cảnh báo không chứa số tiền | Gửi thông báo cảnh báo ngân sách về thiết bị | Ngoài Việt Nam (Hoa Kỳ / hạ tầng toàn cầu của Google) |
| Dịch vụ gửi email xác minh đặt lại PIN *(Brevo / Sendinblue SAS khi bật email thật; mặc định chạy mô phỏng nội bộ không qua bên thứ ba)* | Bên xử lý gửi email giao dịch bảo mật | Địa chỉ email đăng ký và mã xác minh 6 chữ số có hạn 10 phút | Gửi mã xác minh khi chính bạn chọn *"Quên mã PIN?"*, *"Quên mật khẩu?"* hoặc đổi email; gửi thư báo khi mật khẩu/email/tài khoản thay đổi | Nội bộ máy chủ (hoặc Liên minh Châu Âu / Pháp nếu bật Brevo) |

Ngoài các đơn vị trên, chúng tôi chỉ cung cấp dữ liệu khi:
- Có yêu cầu hợp pháp bằng văn bản của cơ quan nhà nước có thẩm quyền theo quy định pháp luật Việt Nam; hoặc
- Trường hợp chia, tách, sáp nhập hoặc chuyển giao quyền vận hành sản phẩm theo quy định pháp luật, trong đó bạn sẽ được thông báo trước và bên kế thừa phải tuân thủ các cam kết bảo vệ dữ liệu không thấp hơn Chính sách này.

## 7. Chuyển dữ liệu cá nhân ra nước ngoài

Do máy chủ ứng dụng (Render), cơ sở dữ liệu đám mây (Supabase đặt tại Singapore) và các dịch vụ tùy chọn của Google LLC (Google Gemini API, Firebase Cloud Messaging) sử dụng hạ tầng đặt ngoài lãnh thổ Việt Nam, việc lưu trữ và xử lý dữ liệu thu thập tại Việt Nam trên các hệ thống này cấu thành hoạt động **chuyển dữ liệu cá nhân xuyên biên giới**.

Các biện pháp bảo vệ được áp dụng khi chuyển dữ liệu ra nước ngoài gồm:
- Mã hóa đường truyền toàn bộ bằng HTTPS/TLS ở bản phát hành;
- Không bao giờ gửi mật khẩu thô, mã PIN thô hoặc khóa bí mật;
- Tự động loại bỏ siêu dữ liệu vị trí GPS/EXIF khỏi ảnh hóa đơn trước khi tải lên kho lưu trữ;
- Không gửi họ tên, email, số điện thoại hay số dư ví khi gọi Google Gemini API, và chỉ thực hiện khi bạn đã bật sự đồng ý riêng cho mục đích này. Ảnh bạn chọn cho AI đọc có thể chứa thông tin hiển thị trên hóa đơn hoặc màn hình (tên cửa hàng, tên người nhận, số tiền); hãy cắt bớt phần không cần thiết trước khi gửi.

## 8. Thời gian xử lý, lưu trữ và khi nào xóa dữ liệu

- **Thời điểm bắt đầu xử lý:** Ngay khi bạn hoàn tất thao tác đồng ý và gửi thông tin đăng ký tài khoản.
- **Trong thời gian tài khoản hoạt động:** Dữ liệu hồ sơ, ví, giao dịch, ngân sách và ảnh đính kèm được lưu trữ để bạn tra cứu và lập báo cáo theo kỳ.
- **Khi bạn xóa một giao dịch trong ứng dụng:** Giao dịch được đánh dấu *xóa mềm* (`deleted_at`) để hỗ trợ khôi phục khi bấm nhầm và giữ toàn vẹn đối soát số dư, không còn hiển thị trong danh sách hay báo cáo.
- **Khi bạn xóa một ảnh đính kèm:** Tệp ảnh trên kho lưu trữ và bản ghi đính kèm tương ứng được xóa vĩnh viễn ngay khi thao tác hoàn tất.
- **Khi bạn đăng xuất trên thiết bị:** Toàn bộ mã phiên và bộ nhớ đệm mã hóa trên thiết bị được xóa sạch.
- **Dữ liệu kỹ thuật ngắn hạn:** Mã xác minh qua email (đặt lại PIN, đặt lại mật khẩu, đổi email) chỉ lưu bản băm và hết hạn sau 10 phút; địa chỉ IP chống dò mật khẩu trong RAM tự giải phóng sau 15–60 phút.
- **Khi chấm dứt và xóa tài khoản:** Khi bạn tự xóa tài khoản trong ứng dụng (*Cài đặt → Quyền riêng tư và dữ liệu → Xóa tài khoản*, cần nhập lại mật khẩu), hệ thống **xóa ngay lập tức** tài khoản cùng toàn bộ dữ liệu giao dịch, ví, ngân sách, cảnh báo, bằng chứng đồng ý và tệp ảnh đính kèm trên hệ thống vận hành chính; thao tác này không hoàn tác được. Nếu bạn gửi yêu cầu xóa qua email, chúng tôi thực hiện trong thời hạn nêu tại Mục 11. Các bản sao lưu tự động của hạ tầng cơ sở dữ liệu (nếu có) sẽ tự động bị ghi đè theo chu kỳ lưu bản sao lưu kỹ thuật của nhà cung cấp hạ tầng, trừ trường hợp pháp luật yêu cầu lưu giữ lâu hơn để giải quyết tranh chấp hoặc nghĩa vụ pháp lý.

## 9. Biện pháp bảo vệ dữ liệu

Chúng tôi chỉ cam kết và mô tả đúng các biện pháp kỹ thuật đang thực sự vận hành trong hệ thống SmartSpend:
- **Mật khẩu và mã PIN:** Băm một chiều có muối bằng `bcrypt` trên máy chủ; trên thiết bị, mã PIN và khóa dữ liệu đệm được bảo vệ bằng `PBKDF2-HMAC-SHA256` (60.000 vòng lặp trên di động) kết hợp `AES-256-GCM` trong vùng lưu trữ an toàn của hệ điều hành (Android Keystore / iOS Keychain).
- **Xác thực hai lớp bắt buộc khi đăng nhập:** Phiên đăng nhập chỉ được cấp quyền truy cập dữ liệu sau khi vượt qua cả bước mật khẩu và bước mã PIN gắn với tài khoản trên máy chủ.
- **Chống dò mã PIN lũy tiến:** Nhập sai mã PIN từ 5 lần liên tiếp bị tạm khóa với thời gian tăng dần (30 giây, 1 phút, 5 phút, 15 phút, 1 giờ); từ lần thứ 10 sẽ thu hồi phiên và buộc xác minh qua email.
- **Bảo vệ trên màn hình thiết bị:** Bật cờ chặn chụp màn hình và che nội dung trong danh sách ứng dụng gần đây trên nền tảng hỗ trợ; có chế độ ẩn số tiền (`••••••`).
- **Tách biệt quyền truy cập ở tầng cơ sở dữ liệu:** Mọi truy vấn dữ liệu tài chính đều lấy định danh người dùng từ mã phiên đã ký số và kiểm tra khóa ngoại kép theo chủ tài khoản.

## 10. Rủi ro và hậu quả không mong muốn có thể xảy ra

Dù áp dụng các biện pháp bảo mật nêu trên, không hệ thống công nghệ thông tin hay truyền dẫn Internet nào an toàn tuyệt đối. Các rủi ro tiềm ẩn bạn cần lưu ý gồm:
- Nguy cơ lộ lọt hoặc truy cập trái phép nếu thiết bị của bạn bị cài mã độc, đã bị bẻ khóa hệ điều hành (*root/jailbreak*), hoặc bạn để lộ mật khẩu và mã PIN cho người khác;
- Tính năng AI trích xuất câu tự nhiên có thể nhận diện nhầm số tiền, ngày hoặc danh mục nếu câu nhập mơ hồ — bạn cần kiểm tra lại bản xem trước trước khi lưu;
- Dữ liệu vừa thay đổi khi mất mạng trên thiết bị có thể bị mất nếu thiết bị hỏng hoặc gỡ ứng dụng trước khi kịp kết nối lại máy chủ;
- Khi bạn rút lại sự đồng ý đối với các mục đích **cần thiết để cung cấp dịch vụ**, chúng tôi sẽ không thể tiếp tục duy trì tài khoản và tính năng đồng bộ dữ liệu cho bạn.

## 11. Quyền và nghĩa vụ của bạn đối với dữ liệu cá nhân

### Quyền của bạn
Theo pháp luật bảo vệ dữ liệu cá nhân Việt Nam, bạn có các nhóm quyền sau:
1. **Quyền được biết** về hoạt động xử lý dữ liệu cá nhân của mình như mô tả tại Chính sách này;
2. **Quyền đồng ý, không đồng ý và rút lại sự đồng ý** bất cứ lúc nào (độc lập cho từng mục đích tùy chọn);
3. **Quyền xem và chỉnh sửa** dữ liệu cá nhân (xem, sửa họ tên, ví, giao dịch, ngân sách ngay trong ứng dụng);
4. **Quyền yêu cầu cung cấp dữ liệu, xóa dữ liệu, hạn chế xử lý dữ liệu và phản đối xử lý dữ liệu**;
5. **Quyền khiếu nại, tố cáo, khởi kiện và yêu cầu bồi thường thiệt hại** theo quy định của pháp luật khi có hành vi vi phạm quy định về bảo vệ dữ liệu cá nhân gây thiệt hại cho bạn;
6. **Quyền tự bảo vệ** hoặc yêu cầu cơ quan, tổ chức có thẩm quyền thực hiện các phương thức bảo vệ quyền dân sự.

### Cách thực hiện quyền
- **Ngay trong ứng dụng:** Vào **Cài đặt → Quyền riêng tư và dữ liệu** để xem thời điểm/phiên bản đồng ý, bật/tắt công tắc AI bên thứ ba và công tắc Thông báo đẩy, sửa họ tên, đổi email (xác minh bằng mã gửi tới email mới), đổi số điện thoại, **tải bản sao dữ liệu** (tệp JSON gồm hồ sơ, cài đặt, ví, danh mục, giao dịch, ngân sách, cảnh báo, gợi ý AI và lịch sử đồng ý) hoặc **xóa tài khoản kèm toàn bộ dữ liệu**; bạn cũng có thể xóa từng ảnh/giao dịch/ví. Các thao tác nhạy cảm yêu cầu nhập lại mật khẩu.
- **Qua yêu cầu hỗ trợ:** Gửi email từ địa chỉ đã đăng ký tới {{CONTACT_EMAIL}} để yêu cầu hạn chế hoặc phản đối xử lý dữ liệu, hoặc khi bạn không tự thực hiện được các quyền nêu trên trong ứng dụng (ví dụ mất quyền truy cập email đã đăng ký). Để bảo vệ bạn khỏi yêu cầu mạo danh, chúng tôi có thể xác minh bạn là chủ tài khoản trước khi thực hiện.

### Thời hạn giải quyết yêu cầu của bạn
Sau khi nhận được yêu cầu đầy đủ và hợp lệ của bạn:
- **Rút lại sự đồng ý, hạn chế xử lý hoặc phản đối xử lý dữ liệu:** Phản hồi tiếp nhận trong **02 ngày làm việc** và hoàn tất thực hiện trong **15 ngày** (hoặc **20 ngày** nếu cần phối hợp với bên xử lý dữ liệu/bên thứ ba). Riêng thao tác tắt công tắc tùy chọn ngay trong ứng dụng có hiệu lực tức thì trên hệ thống.
- **Tự tải bản sao dữ liệu hoặc tự xóa tài khoản trong ứng dụng:** Có hiệu lực ngay khi thao tác hoàn tất.
- **Xem, chỉnh sửa hoặc yêu cầu cung cấp dữ liệu cá nhân:** Hoàn tất trong **10 ngày** (hoặc **15 ngày** nếu cần phối hợp với bên xử lý dữ liệu/bên thứ ba).
- **Yêu cầu xóa dữ liệu cá nhân / xóa tài khoản:** Hoàn tất trong **20 ngày** (hoặc **30 ngày** nếu cần phối hợp với bên xử lý dữ liệu/bên thứ ba).
- Trường hợp phức tạp hoặc cần thiết theo quy định pháp luật, thời hạn trên có thể được gia hạn tối đa **một lần** và chúng tôi sẽ thông báo rõ lý do gia hạn cho bạn trước khi hết hạn ban đầu.

### Nghĩa vụ của bạn
Bạn có nghĩa vụ tự bảo vệ mật khẩu và mã PIN của mình, cung cấp thông tin đăng ký chính xác của chính bạn, không nhập trái phép dữ liệu cá nhân của người khác vào ứng dụng và tuân thủ quy định pháp luật về bảo vệ dữ liệu cá nhân.

## 12. Rút lại sự đồng ý và hệ quả

- Việc rút lại sự đồng ý của bạn **không làm ảnh hưởng đến tính hợp pháp của các hoạt động xử lý dữ liệu đã được thực hiện hợp lệ trước thời điểm chúng tôi nhận được yêu cầu rút lại**.
- Nếu bạn rút lại sự đồng ý đối với **AI bên thứ ba** hoặc **Thông báo đẩy**, bạn vẫn tiếp tục sử dụng đầy đủ mọi tính năng ghi chép ví, giao dịch, ngân sách, báo cáo và bộ phân tích nội bộ của SmartSpend.
- Nếu bạn rút lại sự đồng ý đối với các mục đích **cần thiết để vận hành tài khoản**, tài khoản sẽ được đóng và xử lý xóa dữ liệu theo yêu cầu của bạn tại Mục 11.

## 13. Độ tuổi tối thiểu và bảo vệ dữ liệu trẻ em

SmartSpend dành cho người dùng từ đủ **{{MIN_AGE}} tuổi** trở lên. Khi đăng ký, bạn bắt buộc xác nhận mình từ đủ {{MIN_AGE}} tuổi trở lên. Chúng tôi không chủ đích thu thập dữ liệu cá nhân của người dưới {{MIN_AGE}} tuổi khi chưa có quy trình xác minh tuổi và sự đồng ý hợp lệ theo quy định pháp luật. Nếu phát hiện tài khoản của người dưới {{MIN_AGE}} tuổi được tạo không đúng điều kiện này, chúng tôi sẽ tạm ngừng xử lý và xóa dữ liệu liên quan sau khi thông báo tới địa chỉ email đăng ký.

## 14. Khi xảy ra sự cố vi phạm dữ liệu cá nhân

Trong trường hợp phát hiện hành vi vi phạm quy định bảo vệ dữ liệu cá nhân có nguy cơ gây tổn hại đến quyền và lợi ích hợp pháp của bạn:
- Chúng tôi sẽ lập biên bản, triển khai biện pháp khoanh vùng khắc phục và thông báo cho cơ quan chuyên trách bảo vệ dữ liệu cá nhân chậm nhất trong vòng **72 giờ** kể từ khi phát hiện vi phạm theo quy định pháp luật.
- Đặc biệt, nếu sự cố làm **lộ hoặc mất thông tin tài khoản xác thực hoặc dữ liệu giao dịch tài chính cá nhân** của bạn, chúng tôi sẽ thông báo trực tiếp cho bạn qua email đăng ký hoặc thông báo trong ứng dụng trong thời gian sớm nhất cùng các bước khuyến nghị để bảo vệ tài khoản.

## 15. Quảng cáo, tiếp thị và công cụ phân tích

Theo đúng hiện trạng kỹ thuật của ứng dụng:
- SmartSpend **không** hiển thị quảng cáo trong ứng dụng;
- SmartSpend **không** gửi email hay thông báo đẩy tiếp thị, chào mời thương mại;
- SmartSpend **không** nhúng các bộ công cụ phân tích hành vi người dùng hay theo dõi quảng cáo của bên thứ ba.

Nếu trong tương lai có bất kỳ thay đổi nào liên quan đến nội dung tiếp thị hoặc công cụ phân tích, tính năng đó sẽ mặc định tắt và chỉ hoạt động khi bạn chủ động đồng ý riêng kèm nút từ chối bất cứ lúc nào.

## 16. Thay đổi Chính sách này

Khi cập nhật Chính sách này, chúng tôi sẽ thông báo cho bạn trước ít nhất **{{NOTICE_DAYS}} ngày** thông qua thông báo trong ứng dụng hoặc gửi tới địa chỉ email đăng ký trước ngày bản sửa đổi có hiệu lực. Nếu nội dung thay đổi làm phát sinh mục đích xử lý mới, loại dữ liệu mới hoặc bên nhận dữ liệu mới trọng yếu, chúng tôi sẽ hiển thị màn hình xin lại sự đồng ý rõ ràng của bạn. Nếu không đồng ý, bạn có quyền ngừng sử dụng và yêu cầu cung cấp hoặc xóa dữ liệu cá nhân của mình.

## 17. Liên hệ, khiếu nại và cơ quan có thẩm quyền

Mọi câu hỏi, yêu cầu thực hiện quyền chủ thể dữ liệu hoặc khiếu nại về cách chúng tôi xử lý dữ liệu cá nhân, vui lòng liên hệ:
- **Bên vận hành:** {{OPERATOR_NAME}}
- **Đầu mối phụ trách bảo vệ dữ liệu cá nhân:** {{DPO_CONTACT}}
- **Email:** {{CONTACT_EMAIL}} · **Điện thoại:** {{CONTACT_PHONE}}
- **Địa chỉ:** {{OPERATOR_ADDRESS}}

Nếu bạn không đồng ý với kết quả giải quyết khiếu nại của chúng tôi hoặc nhận thấy quyền lợi hợp pháp về dữ liệu cá nhân bị xâm phạm, bạn có toàn quyền gửi phản ánh, khiếu nại, tố cáo đến **Cơ quan chuyên trách bảo vệ dữ liệu cá nhân thuộc Bộ Công an**, cơ quan quản lý nhà nước về bảo vệ quyền lợi người tiêu dùng, hoặc khởi kiện tại **Tòa án nhân dân có thẩm quyền tại Việt Nam** theo quy định pháp luật.
