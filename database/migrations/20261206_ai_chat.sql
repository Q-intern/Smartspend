-- 06/12/2026: chức năng "Hỏi AI về chi tiêu" (UC20).
-- Server tự chạy các lệnh này khi khởi động (core/migrate.dart); file này để tham khảo hoặc chạy tay.
ALTER TABLE ai_usage DROP CONSTRAINT IF EXISTS chk_ai_feature;
ALTER TABLE ai_usage ADD CONSTRAINT chk_ai_feature CHECK (feature IN ('parse', 'analyze', 'phrase', 'chat'));
