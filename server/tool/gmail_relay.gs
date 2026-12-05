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
 * Script còn chuyển tiếp yêu cầu Gemini (action = 'gemini') khi Google chặn máy chủ theo vị trí; sau khi dán bản mới
 * phải chạy lại hàm thuGui một lần để cấp thêm quyền "kết nối dịch vụ bên ngoài", rồi Triển khai phiên bản mới.
 */
const SECRET = 'THAY_BANG_CHUOI_BI_MAT_CUA_BAN';

function doPost(e) {
  try {
    const d = JSON.parse(e.postData.contents);
    // Chưa thay chuỗi bí mật ở dòng SECRET phía trên (hoặc chuỗi quá ngắn) thì từ chối mọi yêu cầu.
    if (SECRET.length < 32 || d.secret !== SECRET) {
      return out_({ ok: false, error: 'sai_secret' });
    }
    // Gọi Gemini thay cho máy chủ khi Google chặn theo vị trí máy chủ (Render đặt ở Singapore).
    if (d.action === 'gemini') {
      if (!/^[a-z0-9.\-]{3,60}$/.test(String(d.model || '')) || !d.key || !d.body) {
        return out_({ ok: false, error: 'thieu_hoac_sai_du_lieu' });
      }
      const r = UrlFetchApp.fetch('https://generativelanguage.googleapis.com/v1beta/models/' + d.model + ':generateContent', {
        method: 'post', contentType: 'application/json', headers: { 'x-goog-api-key': String(d.key) },
        payload: JSON.stringify(d.body), muteHttpExceptions: true,
      });
      return out_({ ok: true, status: r.getResponseCode(), body: r.getContentText() });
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
