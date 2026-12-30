
SET search_path = market, pg_catalog;

CREATE TABLE market.exchanges (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    order_id    text    NOT NULL,
    product_id  text    NOT NULL,
    replacement text    NOT NULL,
    quantity    integer NOT NULL CHECK (quantity BETWEEN 1 AND 99),
    note        text    NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(product_id) <> '' AND btrim(replacement) <> '' AND btrim(note) <> ''),
    CHECK (octet_length(note) <= 1024),
    CHECK (product_id <> replacement),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

CREATE INDEX exchanges_order_idx ON market.exchanges (tenant, order_id);
