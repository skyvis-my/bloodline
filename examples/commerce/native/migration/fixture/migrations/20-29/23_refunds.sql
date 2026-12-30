
SET search_path = market, pg_catalog;

CREATE TABLE market.refunds (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    order_id   text   NOT NULL,
    amount     bigint NOT NULL CHECK (amount > 0),
    currency   text   NOT NULL,
    reason     text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(currency) <> '' AND btrim(reason) <> ''),
    CHECK (octet_length(reason) <= 512),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

CREATE INDEX refunds_order_idx ON market.refunds (tenant, order_id);
