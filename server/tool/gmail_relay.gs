/**
 * SmartSpend - gửi email bằng Gmail qua Google Apps Script.
 *
 * Cách dùng (xem DEPLOY.md, mục "Gửi email thật"):
 * 1. Vào https://script.google.com bằng tài khoản Gmail sẽ dùng để gửi thư, chọn "Dự án mới".
 * 2. Xóa hết nội dung có sẵn, dán toàn bộ file này vào.
 * 3. Thay giá trị SECRET bên dưới (chỉ có MỘT chỗ, ở dòng const SECRET) bằng một chuỗi ngẫu nhiên dài (giống hệt biến GMAIL_SCRIPT_SECRET trên Render).
 * 4. Chọn hàm "thuGui" rồi bấm Chạy để cấp quyền gửi thư (Google sẽ cảnh báo ứng dụng chưa xác minh:
 *    chọn Nâng cao -> Đi tới dự án (không an toàn) -> Cho phép). Hộp thư sẽ nhận một thư thử.
 * 5. Triển khai -> Tùy chọn triển khai mới -> Loại: Ứng dụng web; Thực thi với tư cách: Tôi;
 *    Ai có quyền truy cập: Bất kỳ ai -> Triển khai. Sao chép "URL ứng dụng web" (kết thúc bằng /exec)
 *    và dán vào biến GMAIL_SCRIPT_URL trên Render.
 *
 * Giới hạn của Gmail cá nhân: khoảng 100 người nhận mỗi ngày.
 */
const SECRET = 'THAY_BANG_CHUOI_BI_MAT_CUA_BAN';

function doPost(e) {
  try {
    const d = JSON.parse(e.postData.contents);
    // Chưa thay chuỗi bí mật ở dòng SECRET phía trên (hoặc chuỗi quá ngắn) thì từ chối mọi yêu cầu.
    if (SECRET.length < 32 || d.secret !== SECRET) {
      return out_({ ok: false, error: 'sai_secret' });
    }
    // Chỉ nhận đúng một địa chỉ người nhận, để script không bị lợi dụng gửi hàng loạt.
    const to = String(d.to || '').trim();
    if (!/^[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+$/.test(to) || !d.subject || !d.body) {
      return out_({ ok: false, error: 'thieu_hoac_sai_du_lieu' });
    }
    MailApp.sendEmail({ to: to, subject: String(d.subject).slice(0, 200), body: String(d.body).slice(0, 5000), name: 'SmartSpend' });
    return out_({ ok: true, remaining: MailApp.getRemainingDailyQuota() });
  } catch (err) {
    return out_({ ok: false, error: String(err) });
  }
}

/** Chạy hàm này một lần trong trình soạn thảo để cấp quyền gửi thư và gửi một thư thử cho chính bạn. */
function thuGui() {
  MailApp.sendEmail(Session.getActiveUser().getEmail(), '[SmartSpend] Thư thử', 'Gmail Apps Script đã gửi được thư.');
}

function out_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
