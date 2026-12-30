
SET search_path = market, pg_catalog;

CREATE TABLE market.reservations (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    product_id text    NOT NULL,
    quantity   bigint  NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(product_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(product_id) BETWEEN 1 AND 64),
    CHECK (quantity BETWEEN 1 AND 1000000000),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
);

CREATE INDEX reservations_product_idx ON market.reservations (tenant, product_id);
