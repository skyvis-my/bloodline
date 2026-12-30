
SET search_path = market, pg_catalog;

CREATE TABLE market.claims (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    order_id   text   NOT NULL,
    kind       text   NOT NULL CHECK (kind IN ('refund', 'fulfillment')),
    amount     bigint NOT NULL CHECK (amount >= 0),
    currency   text   NOT NULL,
    note       text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(currency) <> '' AND btrim(note) <> ''),
    CHECK (amount > 0 OR kind = 'fulfillment'),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

CREATE INDEX claims_order_idx ON market.claims (tenant, order_id);
