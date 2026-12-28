SET LOCAL search_path = hp, pg_catalog, public;
-- Apply the same identifier constraints to callers that bypass HTTP.
ALTER TABLE accounts ADD CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND currency ~ '^[A-Z]{3}$');
ALTER TABLE instructions ADD CHECK (btrim(id) <> '' AND btrim(maker) <> ''
    AND (approved_by IS NULL OR btrim(approved_by) <> '') AND currency ~ '^[A-Z]{3}$');
ALTER TABLE receipts ADD CHECK (request_id ~ '^[a-zA-Z0-9._-]{1,128}$');
CREATE UNIQUE INDEX receipt_instruction ON receipts(tenant, instruction);
CREATE INDEX due_outbox ON outbox(available_at, tenant, instruction) WHERE delivered_at IS NULL;
