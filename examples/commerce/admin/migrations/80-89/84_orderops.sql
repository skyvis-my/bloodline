
SET search_path = market, pg_catalog;

ALTER TABLE market.orders
    ADD COLUMN IF NOT EXISTS metadata jsonb NOT NULL DEFAULT '{}'::jsonb
        CHECK (jsonb_typeof(metadata) = 'object'),
    ADD COLUMN IF NOT EXISTS email text
        CHECK (email IS NULL OR (btrim(email) <> '' AND octet_length(email) <= 254)),
    ADD COLUMN IF NOT EXISTS locale text
        CHECK (locale IS NULL OR (locale COLLATE "C"
            ~ '^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2}|-[0-9]{3})?$')),
    ADD COLUMN IF NOT EXISTS shipping_address jsonb
        CHECK (shipping_address IS NULL OR (
            jsonb_typeof(shipping_address) = 'object'
            AND COALESCE(shipping_address ->> 'country', '') ~ '^[a-z]{2}$' COLLATE "C"
        )),
    ADD COLUMN IF NOT EXISTS billing_address jsonb
        CHECK (billing_address IS NULL OR (
            jsonb_typeof(billing_address) = 'object'
            AND COALESCE(billing_address ->> 'country', '') ~ '^[a-z]{2}$' COLLATE "C"
        )),
    ADD COLUMN IF NOT EXISTS archived_at timestamp with time zone,
    ADD COLUMN IF NOT EXISTS completed_at timestamp with time zone,
    ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone;

CREATE TABLE IF NOT EXISTS market.order_credit_lines (
    tenant       text    NOT NULL,
    id           text    NOT NULL,
    order_id     text    NOT NULL,
    amount       bigint  NOT NULL CHECK (amount BETWEEN 1 AND 1000000000),
    reference    text    NOT NULL,
    reference_id text    NOT NULL,
    metadata     jsonb   NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(metadata) = 'object'),
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, order_id, reference, reference_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''),
    CHECK (btrim(reference) <> '' AND octet_length(reference) <= 128
        AND btrim(reference_id) <> '' AND octet_length(reference_id) <= 128),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

CREATE INDEX IF NOT EXISTS order_credit_lines_order_idx
    ON market.order_credit_lines (tenant, order_id, created_at, id);
