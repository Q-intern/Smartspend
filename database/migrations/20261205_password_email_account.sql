-- Lượt 3 (05/12/2026): Quên/đổi mật khẩu, đổi email, xóa tài khoản trong app, thông báo đẩy theo đồng ý.
-- Server tự chạy các lệnh này khi khởi động (server/lib/src/core/migrate.dart); file này để đọc hoặc chạy tay.

CREATE TABLE IF NOT EXISTS verification_codes (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose       VARCHAR(20)  NOT NULL,                 -- password_reset | email_change
  target_email  VARCHAR(255) NOT NULL,                 -- địa chỉ nhận mã (email mới khi đổi email)
  salt          VARCHAR(64)  NOT NULL,
  code_hash     VARCHAR(128) NOT NULL,                 -- SHA-256(salt:mã), không lưu mã gốc
  attempts      SMALLINT     NOT NULL DEFAULT 0,       -- số lần nhập sai, tối đa 5
  expires_at    TIMESTAMPTZ  NOT NULL,                 -- 10 phút sau khi tạo
  verified_at   TIMESTAMPTZ,
  used_at       TIMESTAMPTZ,                           -- đã dùng hoặc bị vô hiệu (có mã mới, sai 5 lần)
  created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
  CONSTRAINT chk_vc_purpose  CHECK (purpose IN ('password_reset', 'email_change')),
  CONSTRAINT chk_vc_attempts CHECK (attempts >= 0)
);
CREATE INDEX IF NOT EXISTS ix_vc_user ON verification_codes (user_id, purpose, created_at DESC);

CREATE OR REPLACE FUNCTION forbid_consent_delete() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- pg_trigger_depth() = 1: lệnh DELETE gọi thẳng vào bảng -> chặn.
  -- Lớn hơn 1: xóa dây chuyền khi xóa tài khoản (ON DELETE CASCADE từ users) -> cho phép.
  IF pg_trigger_depth() <= 1 THEN
    RAISE EXCEPTION 'Bằng chứng đồng ý chỉ bị xóa cùng tài khoản';
  END IF;
  RETURN OLD;
END $$;
DROP TRIGGER IF EXISTS trg_user_consents_no_delete ON user_consents;
CREATE TRIGGER trg_user_consents_no_delete BEFORE DELETE ON user_consents
  FOR EACH ROW EXECUTE FUNCTION forbid_consent_delete();

ALTER TABLE currency_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE pin_reset_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_consents ENABLE ROW LEVEL SECURITY;
ALTER TABLE verification_codes ENABLE ROW LEVEL SECURITY;

DELETE FROM device_tokens d USING user_settings s
 WHERE s.user_id = d.user_id AND NOT s.push_notifications_enabled;
