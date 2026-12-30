
SET search_path = market, pg_catalog;

ALTER TABLE market.reasons
    ADD COLUMN updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ADD COLUMN deleted_at timestamptz;
