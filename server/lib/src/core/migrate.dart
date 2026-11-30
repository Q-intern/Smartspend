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
  ];
  for (final sql in statements) {
    await db.pool.execute(sql);
  }
}
