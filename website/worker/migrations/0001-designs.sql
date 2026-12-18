-- Move signups from the original one-design-per-account `waitlist` table.
-- Apply worker/schema.sql first. Object keys are `designs/<64 hex>/<uuid>.zip`,
-- so the upload UUID starts at character 74.
INSERT OR IGNORE INTO designs (id, rxlab_id, email, design_name, object_key, size_bytes, created_at, updated_at)
SELECT substr(object_key, 74, 36), rxlab_id, email, design_name, object_key, size_bytes, joined_at, joined_at
FROM waitlist;
