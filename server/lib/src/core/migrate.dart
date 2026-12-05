import 'db.dart';

/// Chạy migration cộng thêm (idempotent) khi khởi động server để CSDL cũ tự tương thích mà không mất dữ liệu.
Future<void> ensureMigrated(Db db) async {
  const statements = <String>[
    'ALTER TABLE users ALTER COLUMN email DROP NOT NULL',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS phone VARCHAR(16)',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS terms_accepted_at TIMESTAMPTZ',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS terms_version VARCHAR(32)',
    'ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_email',
    r"ALTER TABLE users ADD CONSTRAINT chk_users_email CHECK (email IS NULL OR email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')",
    'ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_phone',
    r"ALTER TABLE users ADD CONSTRAINT chk_users_phone CHECK (phone IS NULL OR phone ~ '^\+84[35789][0-9]{8}$')",
    'ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_identity',
    'ALTER TABLE users ADD CONSTRAINT chk_users_identity CHECK (email IS NOT NULL OR phone IS NOT NULL)',
    'DROP INDEX IF EXISTS uq_users_email',
    'CREATE UNIQUE INDEX uq_users_email ON users (lower(email)) WHERE email IS NOT NULL',
    'CREATE UNIQUE INDEX IF NOT EXISTS uq_users_phone ON users (phone) WHERE phone IS NOT NULL',
    'ALTER TABLE wallets ALTER COLUMN name TYPE VARCHAR(50)',
    "ALTER TABLE wallets ADD COLUMN IF NOT EXISTS currency VARCHAR(3) NOT NULL DEFAULT 'VND'",
    "ALTER TABLE wallets ADD COLUMN IF NOT EXISTS note VARCHAR(200) NOT NULL DEFAULT ''",
    'ALTER TABLE wallets ADD COLUMN IF NOT EXISTS include_in_total BOOLEAN NOT NULL DEFAULT TRUE',
    'ALTER TABLE wallets DROP CONSTRAINT IF EXISTS chk_wallet_currency',
    r"ALTER TABLE wallets ADD CONSTRAINT chk_wallet_currency CHECK (currency ~ '^[A-Z]{3}$')",
    '''
    CREATE TABLE IF NOT EXISTS currency_rates (
      user_id          UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      currency         VARCHAR(3)  NOT NULL,
      rate_hundredths  BIGINT      NOT NULL,
      updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
      PRIMARY KEY (user_id, currency),
      CONSTRAINT chk_rate_currency CHECK (currency ~ '^[A-Z]{3}\$' AND currency <> 'VND'),
      CONSTRAINT chk_rate_positive CHECK (rate_hundredths > 0 AND rate_hundredths <= 10000000000)
    )
    ''',
    'DROP TRIGGER IF EXISTS trg_currency_rates_updated ON currency_rates',
    'CREATE TRIGGER trg_currency_rates_updated BEFORE UPDATE ON currency_rates FOR EACH ROW EXECUTE FUNCTION set_updated_at()',
    '''
    CREATE OR REPLACE FUNCTION to_base_vnd(p_amount BIGINT, p_currency VARCHAR, p_rate_hundredths BIGINT)
    RETURNS BIGINT LANGUAGE sql IMMUTABLE PARALLEL SAFE AS \$\$
      SELECT CASE
        WHEN p_currency IS NULL OR p_currency = 'VND' THEN p_amount
        WHEN p_currency IN ('JPY', 'KRW') THEN ROUND((p_amount::numeric * COALESCE(p_rate_hundredths, 0)::numeric) / 100)::bigint
        ELSE ROUND((p_amount::numeric * COALESCE(p_rate_hundredths, 0)::numeric) / 10000)::bigint
      END
    \$\$
    ''',
    'ALTER TABLE transactions ALTER COLUMN category_id DROP NOT NULL',
    'ALTER TABLE transactions ADD COLUMN IF NOT EXISTS to_wallet_id UUID',
    'ALTER TABLE transactions ADD COLUMN IF NOT EXISTS to_amount BIGINT',
    'ALTER TABLE transactions DROP CONSTRAINT IF EXISTS chk_tx_type',
    "ALTER TABLE transactions ADD CONSTRAINT chk_tx_type CHECK (type IN ('income', 'expense', 'transfer'))",
    'ALTER TABLE transactions DROP CONSTRAINT IF EXISTS fk_tx_to_wallet',
    'ALTER TABLE transactions ADD CONSTRAINT fk_tx_to_wallet FOREIGN KEY (to_wallet_id, user_id) REFERENCES wallets (id, user_id)',
    'ALTER TABLE transactions DROP CONSTRAINT IF EXISTS chk_tx_transfer_shape',
    '''
    ALTER TABLE transactions ADD CONSTRAINT chk_tx_transfer_shape CHECK (
      (type = 'transfer'
        AND category_id IS NULL
        AND to_wallet_id IS NOT NULL
        AND to_amount IS NOT NULL
        AND to_amount > 0
        AND to_amount <= 10000000000
        AND wallet_id <> to_wallet_id)
      OR
      (type IN ('income', 'expense')
        AND category_id IS NOT NULL
        AND to_wallet_id IS NULL
        AND to_amount IS NULL)
    )
    ''',
    'CREATE INDEX IF NOT EXISTS ix_tx_to_wallet ON transactions (to_wallet_id) WHERE deleted_at IS NULL AND to_wallet_id IS NOT NULL',
    '''
    CREATE OR REPLACE FUNCTION check_tx_category_type() RETURNS trigger
    LANGUAGE plpgsql AS \$\$
    BEGIN
      IF NEW.type = 'transfer' THEN
        RETURN NEW;
      END IF;
      IF NEW.category_id IS NULL OR NOT EXISTS (SELECT 1 FROM categories c WHERE c.id = NEW.category_id AND c.type = NEW.type) THEN
        RAISE EXCEPTION 'Loại giao dịch (%) không khớp loại danh mục', NEW.type;
      END IF;
      RETURN NEW;
    END \$\$
    ''',
    'ALTER TABLE audit_logs DROP CONSTRAINT IF EXISTS chk_audit_entity',
    "ALTER TABLE audit_logs ADD CONSTRAINT chk_audit_entity CHECK (entity IN ('transaction', 'transfer', 'attachment', 'wallet', 'category', 'budget'))",
    // Lượt 2: PIN gắn tài khoản trên máy chủ, chống dò lũy tiến, quên PIN qua email & sổ cái đồng ý pháp lý.
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_hash TEXT',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_updated_at TIMESTAMPTZ',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_failed_count SMALLINT NOT NULL DEFAULT 0',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_locked_until TIMESTAMPTZ',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS pin_reset_required BOOLEAN NOT NULL DEFAULT FALSE',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS age_verified_at TIMESTAMPTZ',
    'ALTER TABLE users ADD COLUMN IF NOT EXISTS min_age_confirmed SMALLINT',
    'ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_pin_failed',
    'ALTER TABLE users ADD CONSTRAINT chk_users_pin_failed CHECK (pin_failed_count >= 0)',
    'ALTER TABLE user_settings ADD COLUMN IF NOT EXISTS ai_third_party_enabled BOOLEAN NOT NULL DEFAULT FALSE',
    'ALTER TABLE user_settings ADD COLUMN IF NOT EXISTS push_notifications_enabled BOOLEAN NOT NULL DEFAULT FALSE',
    '''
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
    )
    ''',
    'CREATE INDEX IF NOT EXISTS ix_pin_reset_user ON pin_reset_tokens (user_id, created_at DESC)',
    '''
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
    )
    ''',
    'CREATE INDEX IF NOT EXISTS ix_user_consents_lookup ON user_consents (user_id, purpose, recorded_at DESC)',
    '''
    CREATE OR REPLACE FUNCTION forbid_consent_mutation() RETURNS trigger
    LANGUAGE plpgsql AS \$\$
    BEGIN
      RAISE EXCEPTION 'Bảng bằng chứng đồng ý user_consents chỉ cho phép thêm mới, không được ghi đè';
    END \$\$
    ''',
    'DROP TRIGGER IF EXISTS trg_user_consents_no_update ON user_consents',
    'CREATE TRIGGER trg_user_consents_no_update BEFORE UPDATE ON user_consents FOR EACH ROW EXECUTE FUNCTION forbid_consent_mutation()',
    // Lượt 3: Quên/đổi mật khẩu, đổi email, xóa tài khoản và thông báo đẩy theo đồng ý.
    '''
    CREATE OR REPLACE FUNCTION forbid_consent_delete() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  -- pg_trigger_depth() = 1: lệnh DELETE gọi thẳng vào bảng -> chặn.
  -- Lớn hơn 1: xóa dây chuyền khi xóa tài khoản (ON DELETE CASCADE từ users) -> cho phép.
  IF pg_trigger_depth() <= 1 THEN
    RAISE EXCEPTION 'Bằng chứng đồng ý chỉ bị xóa cùng tài khoản';
  END IF;
  RETURN OLD;
END \$\$
    ''',
    'DROP TRIGGER IF EXISTS trg_user_consents_no_delete ON user_consents',
    'CREATE TRIGGER trg_user_consents_no_delete BEFORE DELETE ON user_consents FOR EACH ROW EXECUTE FUNCTION forbid_consent_delete()',
    '''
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
)
    ''',
    'CREATE INDEX IF NOT EXISTS ix_vc_user ON verification_codes (user_id, purpose, created_at DESC)',
    // Bảng mới tạo bằng migrate cũng phải bật RLS như các bảng khác (chặn REST API tự động của Supabase).
    'ALTER TABLE currency_rates ENABLE ROW LEVEL SECURITY',
    'ALTER TABLE pin_reset_tokens ENABLE ROW LEVEL SECURITY',
    'ALTER TABLE user_consents ENABLE ROW LEVEL SECURITY',
    'ALTER TABLE verification_codes ENABLE ROW LEVEL SECURITY',
    // Hỏi AI về chi tiêu và đọc ảnh hóa đơn (06/12): thêm loại lượt 'chat', 'scan' vào bảng đếm lượt AI.
    'ALTER TABLE ai_usage DROP CONSTRAINT IF EXISTS chk_ai_feature',
    "ALTER TABLE ai_usage ADD CONSTRAINT chk_ai_feature CHECK (feature IN ('parse', 'analyze', 'phrase', 'chat', 'scan'))",
    // Mã thiết bị của người chưa đồng ý nhận thông báo đẩy (sót lại từ bản cũ) không được giữ lại.
    'DELETE FROM device_tokens d USING user_settings s WHERE s.user_id = d.user_id AND NOT s.push_notifications_enabled',
  ];
  for (final sql in statements) {
    await db.pool.execute(sql);
  }
}
