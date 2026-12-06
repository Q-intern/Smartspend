# SmartSpend API (v1)

Địa chỉ gốc của mọi API: `/api/v1`. Dữ liệu gửi và nhận dạng JSON (UTF-8). Thời gian theo chuẩn ISO 8601 (UTC). Số tiền là số nguyên, đơn vị đồng, tối đa 10 tỷ đồng (vượt thì trả 400 kèm thông báo nêu rõ giới hạn).

Trừ các API `auth/*` (riêng `auth/pin/change` và `auth/password/change` cần token) và `health`, mọi API đều cần header `Authorization: Bearer <access_token>`. Server lấy mã người dùng từ token, không bao giờ lấy từ dữ liệu gửi lên.

Khi có lỗi, server trả về dạng: `{"error": {"code": "...", "message": "thông báo tiếng Việt"}}`. Các mã HTTP:

| Mã | Ý nghĩa |
|---|---|
| 400 | Dữ liệu không hợp lệ |
| 401 | Chưa đăng nhập hoặc token hết hạn |
| 403 | Không được phép (chưa qua bước PIN, chưa bật thông báo đẩy hoặc chưa đồng ý AI bên thứ ba) |
| 404 | Không tìm thấy, hoặc dữ liệu thuộc người khác |
| 409 | Trùng lặp hoặc xung đột |
| 413 | Dữ liệu quá lớn |
| 415 | Sai loại tệp |
| 423 | Mã PIN bị khóa hẳn, phải đặt lại qua email |
| 429 | Gọi quá nhiều lần |
| 500 | Lỗi máy chủ |
| 502 | Lỗi dịch vụ bên ngoài (kho ảnh, AI) |
| 503 | Máy chủ chưa cấu hình dịch vụ cần dùng (AI đọc ảnh) |

## Tài khoản, Mã PIN bắt buộc và Bằng chứng đồng ý (UC01, UC02, Phần B & Phần A)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| GET | /health | Không cần token. Truy vấn thử CSDL rồi trả `{"status":"ok"}`. |
| POST | /auth/register | `{full_name, email, phone, password, terms_accepted: true, age_confirmed: true, min_age, terms_version, doc_sha256, app_version, locale}` trả về `{status: "pin_setup_required", pin_ticket, user}` (chưa cấp `access_token` cho tới khi tạo PIN). Thiếu `terms_accepted: true` thì `400 terms_required`, thiếu `age_confirmed: true` thì `400 age_required`. Ghi nhận bằng chứng đồng ý chỉ-thêm vào `user_consents`. |
| POST | /auth/login | `{identifier (hoặc email), password}` — nhận Email hoặc SĐT (`0...` / `+84...`). Đúng mật khẩu chỉ trả về `{pin_status: "required"\|"setup_required", pin_ticket (5 phút), user}`, chưa cấp `access_token` cho tới khi qua bước PIN (mọi API dữ liệu trả `403 pin_required` nếu gọi bằng `pin_ticket`). |
| POST | /auth/pin/setup | `Bearer <pin_ticket>` + `{pin, sync_local?}` thiết lập băm PIN (`bcrypt`) lần đầu cho tài khoản chưa có PIN trên máy chủ, sau đó cấp `{access_token, refresh_token, expires_in, user}`. |
| POST | /auth/pin/verify | `Bearer <pin_ticket \| access_token>` + `{pin}` kiểm tra mã PIN với bộ đếm bền vững và khóa lũy tiến (sai 5 lần khóa 30s → 1p → 5p → 15p → 1h; lần 10 thu hồi phiên & trả `423 pin_reset_required`). |
| POST | /auth/pin/change | `Bearer <access_token>` + `{current_pin, new_pin}` đổi mã PIN trên máy chủ. |
| POST | /auth/pin/forgot/request, /verify, /confirm | Luồng "Quên mã PIN?": gửi mã xác minh 6 chữ số tới email đã đăng ký (mặc định chế độ mô phỏng học thuật ghi log máy chủ, hoặc gửi thật qua Gmail Apps Script hay Brevo nếu cấu hình), xác minh OTP rồi đặt PIN mới. |
| POST | /auth/password/forgot/request | Không cần token. `{identifier}` (email hoặc SĐT) gửi mã 6 chữ số (10 phút) tới email đăng ký của tài khoản, trả `{message, expires_in: 600, reset_ticket, delivery}` (`delivery` là chế độ gửi của server: `email` hoặc `simulated`). Phản hồi giống nhau dù tài khoản có tồn tại hay không. Tối đa 5 lần/15 phút mỗi tài khoản (email và SĐT của cùng tài khoản tính chung), 20 lần/15 phút mỗi IP. |
| POST | /auth/password/forgot/confirm | `Bearer <reset_ticket>` + `{code, new_password}`. Sai mã: `400 invalid_code` (còn N lần), sai 5 lần: `429 code_exhausted`, mã hết hạn/đã dùng: `400 code_expired`, mật khẩu yếu: `400 weak_password` (không tính là nhập sai mã). Đúng: đổi mật khẩu, gỡ khóa đăng nhập, **hủy mọi phiên và mã thiết bị**, gửi thư báo; người dùng đăng nhập lại và vẫn phải nhập PIN. Vé loại `code_pending` không dùng được cho các API PIN. |
| POST | /auth/password/change | `Bearer <access_token>` + `{current_password, new_password, refresh_token?}`. Lỗi: `invalid_current_password` (sai 5 lần/15 phút thì `429`), `same_password`, `weak_password`. Giữ phiên có `refresh_token` gửi kèm, hủy các phiên khác, trả `{changed: true, other_sessions_revoked}`. |
| POST | /auth/refresh | `{refresh_token}` xoay vòng cặp token mới (chỉ hợp lệ khi tài khoản đã có PIN và không ở trạng thái `pin_reset_required`). |
| POST | /auth/logout | `{refresh_token, push_token?}` hủy phiên hiện tại và mã thiết bị. |
| GET, PATCH | /me | Thông tin tài khoản, trạng thái đồng ý hiện hành (`consents`) và cập nhật họ tên (`PATCH /me`). Đổi email/SĐT dùng các API `/account/*` bên dưới. |
| GET, POST | /consents | Đọc lịch sử đồng ý hoặc ghi thêm bản ghi đồng ý/rút lại chỉ-thêm (`terms_and_privacy`, `age_confirmation`, `third_party_ai`, `push_notifications`). |
| GET, PATCH | /settings | `{budget_alerts_enabled, smart_alerts_enabled, ai_third_party_enabled, push_notifications_enabled, timezone}` |
| POST, DELETE | /devices | `{push_token, platform}` đăng ký hoặc hủy mã nhận thông báo đẩy (chỉ cho phép khi `push_notifications_enabled = true`). Server chỉ gửi thông báo đẩy tới người dùng đang bật `push_notifications_enabled`. |
| POST | /account/email/request | `{new_email, password}` xác nhận mật khẩu rồi gửi mã 6 chữ số tới **email mới**, trả `{masked_email, expires_in, delivery}`. Lỗi: `invalid_password`, `invalid_email`, `same_email`, `409 email_taken`. |
| POST | /account/email/confirm | `{code}` (mã mới nhất). Đúng thì đổi email, gửi thư báo tới email cũ, trả hồ sơ như `GET /me`. Lỗi như mã quên mật khẩu (`invalid_code`, `code_exhausted`, `code_expired`); email mới đã bị tài khoản khác dùng trong lúc chờ thì `409 email_taken` và mã không bị tiêu. |
| PATCH | /account/phone | `{phone, password}` đổi số điện thoại (chuẩn hóa `+84...`), trả hồ sơ. Lỗi: `invalid_phone`, `invalid_password`, `same_phone`, `409 phone_taken`. Chưa xác minh bằng SMS (giống lúc đăng ký). |
| GET | /account/export | Tải bản sao dữ liệu dạng tệp JSON (`content-disposition: attachment`): hồ sơ, cài đặt, đồng ý, ví, tỷ giá, danh mục, giao dịch (kể cả đã xóa mềm), thông tin ảnh (không kèm tệp), ngân sách, cảnh báo, gợi ý AI, 100 phiên đăng nhập và 1.000 dòng nhật ký thay đổi gần nhất. Không chứa mật khẩu, PIN, mã xác minh, token, khóa tệp ảnh. Tối đa 5 lần/giờ. |
| POST | /account/delete | `{password}` xóa tài khoản và toàn bộ dữ liệu (khóa ngoại `ON DELETE CASCADE`), xóa tệp ảnh trong kho, gửi thư báo; trả `204`. Sai mật khẩu: `400 invalid_password` (5 lần/15 phút). Không hoàn tác được. |

## Ví & Chuyển tiền giữa các ví (UC04 & Mục 10–11)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| GET | /wallets | `{items, total_balance, total_approx, rates}`. `total_balance` tính trên các ví đang dùng có `include_in_total = true`, quy đổi ngoại tệ về VND theo `rates` (`rate_hundredths`). |
| POST | /wallets | `{name (≤50), type: cash/bank/ewallet, currency? (ISO 4217), exchange_rate_hundredths?, initial_balance?, note? (≤200), include_in_total?}`. Số dư ban đầu được ghi thành một giao dịch hệ thống "Số dư ban đầu". |
| PATCH | /wallets/:id | `{name?, type?, currency?, exchange_rate_hundredths?, note?, include_in_total?}`. Đơn vị tiền tệ bị khóa (`409 currency_locked`) khi ví đã có giao dịch hoặc số dư khác 0. Không sửa trực tiếp số dư. |
| POST | /wallets/:id/adjust | `{balance}` tạo giao dịch điều chỉnh để số dư khớp với số dư thực tế. |
| POST | /wallets/:id/archive, /unarchive | Lưu trữ hoặc dùng lại ví. Luôn giữ ít nhất 1 ví đang dùng. |
| DELETE | /wallets/:id | Chỉ xóa được khi ví chưa từng có giao dịch thu/chi/chuyển tiền nào và không phải ví cuối cùng. |
| POST | /transfers | `{idempotency_key?, from_wallet_id, to_wallet_id, amount, to_amount?, occurred_at?, note?}` tạo giao dịch chuyển tiền nguyên tử trong 1 DB transaction (trừ ví nguồn, cộng ví đích). Không tính vào Thu/Chi/Chênh lệch/Báo cáo/Ngân sách. |
| GET, PATCH, DELETE | /transfers/:id | Chi tiết, cập nhật nguyên tử hai đầu hoặc xóa mềm hoàn lại số dư hai ví của giao dịch chuyển tiền. |

## Danh mục (UC05)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| GET | /categories?include_hidden=true | Danh sách danh mục. |
| POST | /categories | `{name, type, icon?, color?}`. Tên không trùng trong cùng loại. |
| PATCH | /categories/:id | `{name?, icon?, color?, is_hidden?}`. Danh mục mặc định chỉ được đổi `is_hidden`. |
| DELETE | /categories/:id?move_to=:id2 | Nếu danh mục đang có giao dịch thì bắt buộc gửi `move_to` (danh mục cùng loại) để chuyển giao dịch sang. Giao dịch đã xóa (không còn hiển thị) được chuyển theo; nếu chỉ còn loại này thì chuyển sang "Chi khác"/"Thu khác" mà không cần `move_to`. Không gửi `move_to` mà danh mục là danh mục duy nhất của một ngân sách thì trả 409 `category_in_budget` (kèm tên ngân sách), cần sửa hoặc xóa ngân sách đó trước. |

## Giao dịch (UC06, UC07, UC08)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| GET | /transactions | Tham số: `q` (tìm không dấu), `from`, `to`, `type`, `category_id`, `wallet_id`, `limit` (tối đa 50), `cursor`. Trả về `{items, next_cursor, totals}`. |
| POST | /transactions | `{idempotency_key, type, amount, category_id, wallet_id, occurred_at?, note?, source?}`. Gửi trùng `idempotency_key` thì trả lại giao dịch cũ. Có thể trả kèm `warnings: ["over_balance"]`. |
| GET | /transactions/:id | Chi tiết giao dịch, gồm danh sách ảnh. Giao dịch đã xóa mềm vẫn xem được theo mã, khi đó `deleted_at` khác null (danh sách GET /transactions không trả về giao dịch đã xóa). |
| PATCH | /transactions/:id | Sửa giao dịch. Server hoàn tác ảnh hưởng cũ rồi áp dụng giá trị mới lên số dư ví. Giao dịch hệ thống (`source = system`: số dư ban đầu, điều chỉnh số dư) không sửa được, trả 400 `system_transaction`; muốn đổi số dư thì dùng `POST /wallets/:id/adjust`. Giao dịch đã xóa trả 404. Sửa số tiền, danh mục hoặc loại thì server xét lại cảnh báo ngân sách và chi bất thường của giao dịch này. |
| DELETE | /transactions/:id | Xóa mềm và hoàn lại số dư; gỡ các cảnh báo không còn đúng (xem phần cảnh báo). Giao dịch hệ thống (`source = system`) không xóa được, trả 400 `system_transaction`. |
| POST | /transactions/:id/restore | Hoàn tác thao tác xóa; xét lại cảnh báo ngân sách và chi bất thường. |
| POST | /transactions/bulk-delete | `{ids: [...]}` xóa nhiều giao dịch (tối đa 100). Có mã không tồn tại hoặc giao dịch hệ thống thì không xóa giao dịch nào (404 hoặc 400 `system_transaction`). |

## Ảnh giao dịch (UC06.1)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| POST | /transactions/:id/attachments | Body là bytes của ảnh (`application/octet-stream`), tối đa 5 MB, nhận JPEG/PNG/WebP. Server xác định loại tệp bằng nội dung, mã hóa lại thành JPEG (xóa EXIF, cạnh dài tối đa 1600 px). Mỗi giao dịch tối đa 3 ảnh. |
| GET | /transactions/:id/attachments | Danh sách ảnh của giao dịch. |
| GET | /attachments/:id | Tải ảnh. Chỉ chủ giao dịch mới tải được. |
| DELETE | /attachments/:id | Xóa ảnh. |

## Ngân sách và cảnh báo (UC09, UC10, UC13)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| GET | /budgets, /budgets/:id | Mỗi ngân sách gồm: `spent`, `remaining`, `percent`, `days_left`, `daily_allowance`, `status` (green/yellow/red). `percent` làm tròn xuống 1 chữ số (79,96% thành 79,9) nên chưa chi đủ 80%/100% hạn mức thì không hiện 80%/100%; ngưỡng cảnh báo và `status` so bằng số tiền thật. |
| POST | /budgets | `{name, amount_limit, period: week/month, scope: all/categories, category_ids?}`. Không tạo được hai ngân sách trùng phạm vi và chu kỳ. |
| PATCH | /budgets/:id | `{name?, amount_limit?, category_ids?}` sửa tên, hạn mức, danh mục. Không đổi được `period`, `scope` (trả 400; muốn đổi thì tạo ngân sách mới). Danh mục gửi lên giống danh mục hiện tại thì không kiểm tra trùng phạm vi. |
| DELETE | /budgets/:id | Xóa ngân sách, không xóa giao dịch; các cảnh báo của ngân sách đó bị gỡ. |
| GET | /alerts | Tham số: `limit` (mặc định 30, tối đa 50), `before` (thời điểm ISO 8601: chỉ lấy cảnh báo gửi trước mốc này, dùng để tải thêm). Trả về `{items, unread_count}`, mới nhất trước. Mỗi ngưỡng 80%/100% chỉ báo một lần mỗi kỳ; nếu mức đã dùng giảm xuống dưới ngưỡng (xóa/sửa khoản chi, tăng hạn mức) thì cảnh báo đó bị gỡ và lần chạm sau được báo lại. Khoản chi bị cảnh báo bất thường bị xóa, hoặc được sửa hết bất thường, thì cảnh báo cũng bị gỡ (trừ cảnh báo đã bấm "Bình thường"). |
| POST | /alerts/:id/read, /alerts/read-all | Đánh dấu đã đọc. |
| POST | /alerts/:id/feedback | `{feedback: "normal"}`: lần sau không cảnh báo bất thường cho danh mục này nữa. |

## AI (UC11, UC12, UC13, UC20)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| POST | /ai/parse | `{text}` (tối đa 300 ký tự) trả về `{engine, items: [bản xem trước], remaining_today}`. API không tự lưu giao dịch. Số tiền đọc được luôn là đồng nên chỉ ghép với ví VND (ví ngoại tệ không được chọn, `wallet_id` để trống). Câu nhập bằng giọng nói đi qua cùng API này: số đọc bằng chữ đứng trước đơn vị tiền được đổi sang chữ số trước khi đọc ("hai mươi lăm nghìn" → "25 nghìn", "hai triệu ba trăm nghìn" → "2 triệu 300 nghìn"). |
| GET | /ai/insights | Các thẻ gợi ý gần nhất (lấy từ cache). |
| POST | /ai/insights/analyze | Phân tích ngay. Mỗi ngày được gọi giới hạn số lần (`AI_ANALYZE_PER_DAY`). Tháng hiện tại chưa có khoản chi nào thì trả 400 `not_enough_data`, không trừ lượt và giữ nguyên thẻ cũ. |
| PATCH | /ai/insights/:id | `{status: acted/dismissed}` |
| GET | /ai/forecast | Dự báo cuối kỳ cho từng ngân sách. Cần ít nhất 2 tuần dữ liệu (`enough_data`); kỳ ngân sách mới bắt đầu dưới 3 ngày thì `too_early: true`. Khi chưa đủ điều kiện, `projected_total` và `projected_hit_at` là null, `will_exceed` là false. |
| POST | /ai/chat | Hỏi AI về chi tiêu (UC20). `{question, context?}` (question 1–300 ký tự) trả về `{engine: gemini/basic, intent, period, answer, context, remaining_today}`. `context` là ngữ cảnh câu vừa hỏi (`intent, period, days, category_id, wallet_id, keyword`); app gửi lại cùng câu sau để hỏi tiếp kiểu "còn tháng trước thì sao?". Server kiểm tra lại context (danh mục, ví phải của người dùng). AI chỉ chọn `intent` (spend_total, income_total, compare, top_categories, top_expenses, daily_average, by_day, list_transactions, net, budget_status, wallet_balance, unknown) và tham số (kỳ: today, yesterday, this_week, last_week, this_month, last_month, this_year, last_year, last_7_days, last_30_days, last_n_days kèm `days` 1–366, month kèm `month` 1–12 và `year` tùy chọn, year kèm `year`; danh mục, ví, từ khóa ghi chú); server tự tính số liệu và ghép `answer`. Kỳ không có dữ liệu thì `answer` cho biết khoản gần nhất trước kỳ đó hoặc ngày bắt đầu ghi chép. Không lưu câu hỏi. Tối đa `AI_CHAT_PER_DAY` câu mỗi ngày (mặc định 30), hết lượt trả 429 `ai_limit`. |
| POST | /ai/scan | AI đọc ảnh hóa đơn hoặc ảnh chụp màn hình (Grab, Shopee, MoMo, chuyển khoản...) thành bản nháp giao dịch (UC21). Thân yêu cầu là **byte ảnh** (`application/octet-stream`, JPEG/PNG/WebP, tối đa 5 MB). Server kiểm tra chữ ký tệp, mã hóa lại JPEG (xóa EXIF/GPS, cạnh dài tối đa 1600 px) rồi gửi kèm danh sách tên danh mục/ví cho Gemini. Trả về `{engine: gemini, kind: receipt/payment/income/other, merchant, total, items:[{type, amount, category_id, wallet_id, occurred_at, note, missing}], warnings, remaining_today}`. Hóa đơn nhiều món được gộp theo danh mục, tối đa 8 khoản; chỉ ghép với ví VND; ví đọc được ở một khoản dùng cho các khoản còn lại; tổng các khoản lệch tổng trên ảnh thì có cảnh báo. Không lưu ảnh, không lưu kết quả; app cho sửa rồi mới gọi `POST /transactions`. Chỉ chạy khi máy chủ có Gemini (không có thì 503 `ai_unavailable`) và người dùng đã đồng ý AI bên thứ ba (không thì 403 `ai_consent_required`). Tối đa `AI_SCAN_PER_DAY` ảnh mỗi ngày (mặc định 15). |

## Báo cáo (UC14)
| Phương thức | Đường dẫn | Mô tả |
|---|---|---|
| GET | /reports/overview | Dữ liệu màn hình chính. |
| GET | /reports/summary | Tham số: `period` (day/week/month/year/custom), `offset`, `from`, `to`, `wallet_id`, `wallet_type` (cash/bank). Trả về thu, chi, chênh lệch và so sánh với kỳ trước. Nếu kỳ chưa kết thúc thì so với cùng số ngày của kỳ trước. |
| GET | /reports/categories | Thêm tham số `type`. Danh mục chiếm dưới 3% được gộp vào "Khác". `from`, `to` là ngày đầu và ngày cuối của kỳ (tính giống `/reports/summary`). |
| GET | /reports/trend | Thêm tham số `group` (day/week/month). Mỗi mốc ghi ngày bắt đầu; mốc đầu tiên không sớm hơn ngày đầu kỳ (vd xem tháng 11 theo tuần thì mốc đầu là 01/11). |

## Danh sách mã lỗi

Sinh tự động từ code server (`ApiError` trong `server/lib`). Cột "Thông báo" là nội dung trường `message` server trả về (… là phần thay đổi theo tình huống).

| HTTP | Mã lỗi (`code`) | Thông báo |
|---|---|---|
| 400 | `age_required` | Bạn cần xác nhận đủ độ tuổi tối thiểu để tiếp tục |
| 400 | `category_type_mismatch` | Loại giao dịch không khớp loại danh mục |
| 400 | `code_expired` | Mã xác minh đã hết hạn hoặc không còn hiệu lực. Hãy gửi lại mã mới. |
| 400 | `default_category` | Danh mục mặc định chỉ được ẩn hoặc hiện |
| 400 | `invalid_category` | Danh mục không hợp lệ |
| 400 | `invalid_code` | Mã xác minh không đúng. Còn … lần thử. |
| 400 | `invalid_current_password` | Mật khẩu hiện tại không đúng |
| 400 | `invalid_email` | Email không đúng định dạng |
| 400 | `invalid_identifier` | Vui lòng nhập email hoặc số điện thoại đã đăng ký |
| 400 | `invalid_input` | Dữ liệu gửi lên không hợp lệ (mặc định của lỗi 400) |
| 400 | `invalid_password` | Mật khẩu không đúng |
| 400 | `invalid_phone` | Số điện thoại di động Việt Nam không hợp lệ (10 số bắt đầu bằng 03, 05, 07, 08, 09 hoặc +84) |
| 400 | `invalid_purpose` | Mục đích đồng ý không hợp lệ |
| 400 | `invalid_reset_code` | Mã xác minh không đúng. Còn … lần thử. |
| 400 | `invalid_reset_token` | Yêu cầu đặt lại mã PIN không hợp lệ hoặc đã được sử dụng. |
| 400 | `invalid_wallet` | Ví không hợp lệ |
| 400 | `no_registered_email` | Tài khoản này chưa có địa chỉ email đăng ký để nhận mã xác minh. Vui lòng liên hệ bộ phận hỗ trợ. |
| 400 | `not_enough_data` | Tháng này chưa có khoản chi nào nên chưa phân tích được. Hãy ghi thêm vài khoản chi rồi thử lại. |
| 400 | `pin_not_set` | Tài khoản chưa thiết lập mã PIN |
| 400 | `reset_code_expired` | Mã xác minh đã hết hạn hoặc không còn hiệu lực. Hãy gửi lại mã mới. |
| 400 | `same_email` | Email mới trùng với email hiện tại |
| 400 | `same_password` | Mật khẩu mới phải khác mật khẩu hiện tại |
| 400 | `same_phone` | Số điện thoại mới trùng với số hiện tại |
| 400 | `same_wallet` | Ví nguồn và ví nhận phải khác nhau |
| 400 | `system_transaction` | Giao dịch hệ thống không sửa được, hãy dùng điều chỉnh số dư |
| 400 | `terms_required` | Bạn cần đồng ý để tiếp tục |
| 400 | `use_transfer_endpoint` | Giao dịch chuyển tiền được sửa qua /transfers/… |
| 400 | `wallet_archived` | Ví đã được lưu trữ, hãy chọn ví khác |
| 400 | `weak_password` | Mật khẩu mới không hợp lệ |
| 401 | `invalid_credentials` | Sai thông tin đăng nhập (thông báo chung, không cho biết sai email/SĐT hay mật khẩu) |
| 401 | `invalid_pin` | Mã PIN không đúng. Còn … lần thử trước khi tạm khóa. |
| 401 | `pin_session_expired` | Phiên chờ thiết lập mã PIN đã hết hạn (quá 5 phút). Vui lòng đăng nhập lại. |
| 401 | `reset_session_expired` | Phiên xác minh email đã hết hạn. Vui lòng yêu cầu gửi mã mới. |
| 401 | `reset_token_expired` | Phiên đặt lại mã PIN đã hết hạn. Vui lòng xác minh lại email. |
| 401 | `session_revoked` | Phiên đăng nhập đã bị thu hồi, vui lòng đăng nhập lại |
| 401 | `token_expired` | Phiên đăng nhập đã hết hạn |
| 401 | `unauthorized` | Phiên đăng nhập không hợp lệ |
| 403 | `pin_required` | Vui lòng hoàn tất xác thực mã PIN trước khi truy cập dữ liệu |
| 403 | `ai_consent_required` | Cần bật "Xử lý bằng AI bên thứ ba" trong Cài đặt → Quyền riêng tư và dữ liệu để AI đọc ảnh. |
| 403 | `push_consent_required` | Thông báo đẩy đang tắt trong mục Quyền riêng tư và dữ liệu. |
| 404 | `not_found` | Không tìm thấy dữ liệu hoặc dữ liệu không thuộc người dùng |
| 409 | `attachment_limit` | Mỗi giao dịch chỉ được đính kèm tối đa 3 ảnh |
| 409 | `category_in_budget` | Danh mục đang là danh mục duy nhất của ngân sách …. Hãy sửa hoặc xóa ngân sách đó trước. |
| 409 | `category_in_use` | Danh mục đang có giao dịch, hãy chọn danh mục để chuyển sang |
| 409 | `conflict` | Xung đột dữ liệu (mặc định của lỗi 409) |
| 409 | `currency_locked` | Không thể đổi đơn vị tiền tệ khi ví đã có giao dịch hoặc số dư khác 0 |
| 409 | `duplicate_budget` | Đã có ngân sách toàn bộ cho chu kỳ này |
| 409 | `duplicate_name` | Tên danh mục đã tồn tại trong loại này |
| 409 | `email_taken` | Email đã được sử dụng |
| 409 | `last_wallet` | Phải giữ lại ít nhất một ví đang dùng |
| 409 | `phone_taken` | Số điện thoại đã được sử dụng |
| 409 | `pin_already_set` | Tài khoản đã có mã PIN. Vui lòng nhập mã PIN để hoàn tất đăng nhập. |
| 409 | `wallet_has_transactions` | Ví đã có giao dịch, hãy lưu trữ thay vì xóa |
| 413 | `too_large` | Dữ liệu gửi lên quá lớn |
| 415 | `unsupported_type` | Chỉ nhận ảnh JPEG, PNG hoặc WebP |
| 423 | `pin_reset_required` | Bạn đã nhập sai mã PIN 10 lần liên tiếp. Phiên đăng nhập đã bị hủy — vui lòng chọn "Quên mã PIN?" để xác minh email. |
| 429 | `ai_limit` | Đã dùng hết lượt AI trong ngày cho chức năng này (đọc câu, đọc ảnh, hỏi đáp, phân tích hoặc viết cảnh báo) |
| 429 | `code_exhausted` | Bạn đã nhập sai mã xác minh 5 lần. Vui lòng yêu cầu gửi mã mới. |
| 429 | `login_locked` | Đăng nhập sai quá nhiều lần, tạm khóa 15 phút |
| 429 | `pin_locked` | Nhập sai mã PIN nhiều lần, tạm khóa theo thời gian tăng dần |
| 429 | `rate_limited` | Bạn thao tác quá nhanh, vui lòng thử lại sau |
| 429 | `reset_code_exhausted` | Bạn đã nhập sai mã xác minh 5 lần. Vui lòng yêu cầu gửi mã mới. |
| 500 | `server_error` | Lỗi máy chủ, vui lòng thử lại |
| 502 | `ai_failed` | AI chưa đọc được ảnh này. Thử lại sau ít phút hoặc nhập tay. |
| 502 | `storage_error` | Máy chủ chưa lưu được ảnh (lỗi kho ảnh). Ảnh vẫn được giữ trên máy để thử lại sau. |
| 503 | `ai_unavailable` | Máy chủ chưa cấu hình AI nên chưa đọc được ảnh. Hãy nhập tay. |
