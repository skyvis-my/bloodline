
SET search_path = market, pg_catalog;

CREATE TABLE market.variants (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    product_id text    NOT NULL,
    sku        text    NOT NULL,
    title      text    NOT NULL,
    unit_price bigint  NOT NULL CHECK (unit_price >= 0),
    options    jsonb   NOT NULL,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, sku),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(product_id) <> ''
        AND btrim(sku) <> '' AND btrim(title) <> ''),
    CHECK (jsonb_typeof(options) = 'object' AND options <> '{}'::jsonb),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
);

CREATE INDEX variants_product_idx ON market.variants (tenant, product_id);
