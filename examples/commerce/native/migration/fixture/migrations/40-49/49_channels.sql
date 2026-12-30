
SET search_path = market, pg_catalog;

CREATE TABLE market.channel_products (
    tenant     text   NOT NULL,
    channel_id text   NOT NULL,
    product_id text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, channel_id, product_id),
    FOREIGN KEY (tenant, channel_id) REFERENCES market.channels(tenant, id),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(channel_id) <> '' AND btrim(product_id) <> ''),
    CHECK (octet_length(channel_id) BETWEEN 1 AND 64 AND octet_length(product_id) BETWEEN 1 AND 64)
);

CREATE INDEX channel_products_product_idx ON market.channel_products (tenant, product_id);
