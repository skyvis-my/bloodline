
SET search_path = market, pg_catalog;

CREATE TABLE market.pricelists (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    name       text   NOT NULL,
    currency   text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK (id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'),
    CHECK (btrim(name) <> '' AND length(name) <= 256),
    CHECK (octet_length(currency) = 3
        AND translate(currency, 'abcdefghijklmnopqrstuvwxyz', '') = '')
);

CREATE TABLE market.prices (
    tenant       text   NOT NULL,
    pricelist_id text   NOT NULL,
    product_id   text   NOT NULL,
    price        bigint NOT NULL CHECK (price BETWEEN 0 AND 100000000),
    PRIMARY KEY (tenant, pricelist_id, product_id),
    CHECK (btrim(tenant) <> '' AND btrim(pricelist_id) <> ''),
    CHECK (product_id ~ '^[a-z0-9_-]{1,64}$'),
    FOREIGN KEY (tenant, pricelist_id) REFERENCES market.pricelists(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
);

CREATE INDEX prices_product_idx ON market.prices (tenant, product_id);
