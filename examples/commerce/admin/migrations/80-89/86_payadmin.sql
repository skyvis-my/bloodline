
SET search_path = market, pg_catalog;

ALTER TABLE market.payment_collections
    ADD COLUMN manual boolean NOT NULL DEFAULT false,
    ADD COLUMN requested_by text,
    ADD CHECK (manual = (requested_by IS NOT NULL)),
    ADD CHECK (requested_by IS NULL OR requested_by COLLATE "C" ~ '^[A-Za-z0-9_-]{1,64}$');

CREATE UNIQUE INDEX collection_manual_claim ON market.payment_collections (tenant, cart_id) WHERE manual;

CREATE INDEX capture_collection ON market.payment_captures (tenant, collection_id);
