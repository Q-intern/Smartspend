-- =====================================================================
-- Migration 2026-11-30 (Lượt 2):
--   Phần B: Lưu băm mã PIN có muối theo tài khoản trên máy chủ, chống dò PIN
--           lũy tiến bền vững, và mã xác minh email đặt lại PIN.
--   Phần A: Xác nhận độ tuổi, công tắc đồng ý tùy chọn (AI bên thứ ba &
--           thông báo đẩy), và bảng bằng chứng đồng ý chỉ-thêm (user_consents).
-- Chỉ thêm cột/bảng/ràng buộc tương thích ngược; giữ nguyên dữ liệu hiện có.
-- =====================================================================

-- 1. Mở rộng bảng users: PIN băm có muối (bcrypt), đếm sai lũy tiến bền vững, xác nhận tuổi.
ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_hash TEXT;
ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_updated_at TIMESTAMPTZ;
ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_failed_count SMALLINT NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_locked_until TIMESTAMPTZ;
ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_reset_required BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE users ADD COLUMN IF NOT EXISTS age_verified_at TIMESTAMPTZ;
ALTER TABLE users ADD COLUMN IF NOT EXISTS min_age_confirmed SMALLINT;

ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_pin_failed;
ALTER TABLE users ADD CONSTRAINT chk_users_pin_failed CHECK (pin_failed_count >= 0);

-- 2. Mở rộng bảng user_settings: các mục đích tùy chọn mặc định TẮT (A4-c).
ALTER TABLE user_settings ADD COLUMN IF NOT EXISTS ai_third_party_enabled BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE user_settings ADD COLUMN IF NOT EXISTS push_notifications_enabled BOOLEAN NOT NULL DEFAULT FALSE;

-- 3. Bảng pin_reset_tokens: mã xác minh email đặt lại PIN (chỉ lưu bản băm SHA-256 có muối).
CREATE TABLE IF NOT EXISTS pin_reset_tokens (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id            UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  salt               VARCHAR(64)  NOT NULL,
  code_hash          VARCHAR(128) NOT NULL,
  verify_token_hash  VARCHAR(128),
  attempts           SMALLINT     NOT NULL DEFAULT 0,
  expires_at         TIMESTAMPTZ  NOT NULL,
  verified_at        TIMESTAMPTZ,
  used_at            TIMESTAMPTZ,
  created_at         TIMESTAMPTZ  NOT NULL DEFAULT now(),
  CONSTRAINT chk_pin_reset_attempts CHECK (attempts >= 0)
);
CREATE INDEX IF NOT EXISTS ix_pin_reset_user ON pin_reset_tokens (user_id, created_at DESC);

-- 4. Bảng user_consents: sổ cái bằng chứng đồng ý chỉ-thêm (append-only, A4-d).
-- Không lưu địa chỉ IP hay thông tin ngoài mức cần thiết; chỉ xóa khi xóa hẳn tài khoản (ON DELETE CASCADE).
CREATE TABLE IF NOT EXISTS user_consents (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose        VARCHAR(40)  NOT NULL,
  granted        BOOLEAN      NOT NULL,
  recorded_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
  legal_version  VARCHAR(32)  NOT NULL,
  doc_sha256     VARCHAR(128) NOT NULL,
  app_version    VARCHAR(32)  NOT NULL,
  locale         VARCHAR(16)  NOT NULL DEFAULT 'vi',
  source         VARCHAR(24)  NOT NULL,
  CONSTRAINT chk_consent_purpose CHECK (
    purpose IN ('terms_and_privacy', 'age_confirmation', 'third_party_ai', 'push_notifications')
  ),
  CONSTRAINT chk_consent_source CHECK (
    source IN ('register', 'consent_gate', 'settings', 'ai_prompt')
  )
);
CREATE INDEX IF NOT EXISTS ix_user_consents_lookup ON user_consents (user_id, purpose, recorded_at DESC);

CREATE OR REPLACE FUNCTION forbid_consent_mutation() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Bảng bằng chứng đồng ý user_consents chỉ cho phép thêm mới, không được ghi đè';
END $$;

DROP TRIGGER IF EXISTS trg_user_consents_no_update ON user_consents;
CREATE TRIGGER trg_user_consents_no_update BEFORE UPDATE ON user_consents
  FOR EACH ROW EXECUTE FUNCTION forbid_consent_mutation();
