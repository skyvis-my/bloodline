-- Catalog schema for the market tenant model. This is the first migration, so it
-- creates its own schema and pins the search_path; nothing here depends on the
-- Critical or hp migrations. No grants are declared: provisioning decides which
-- logins reach these tables.

SET search_path = market, pg_catalog;

CREATE SCHEMA IF NOT EXISTS market;

CREATE TABLE market.products (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    title      text    NOT NULL,
    unit_price bigint  NOT NULL CHECK (unit_price >= 0),
    stock      bigint  NOT NULL CHECK (stock >= 0),
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '')
);

CREATE TABLE market.carts (
    tenant    text    NOT NULL,
    id        text    NOT NULL,
    subject   text    NOT NULL,
    version   bigint  NOT NULL DEFAULT 1,
    completed boolean NOT NULL DEFAULT false,
    quote     jsonb,
    details   jsonb,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (version >= 1)
);

CREATE TABLE market.lines (
    tenant     text    NOT NULL,
    cart_id    text    NOT NULL,
    product_id text    NOT NULL,
    quantity   integer NOT NULL CHECK (quantity BETWEEN 1 AND 99),
    PRIMARY KEY (tenant, cart_id, product_id),
    CHECK (btrim(tenant) <> '' AND btrim(cart_id) <> '' AND btrim(product_id) <> ''),
    FOREIGN KEY (tenant, cart_id) REFERENCES market.carts(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
);

-- The lines primary key leads with tenant and cart_id, so the product side of each
-- cart needs its own index for stock lookups and for the FK check on product removal.
CREATE INDEX lines_product_idx ON market.lines (tenant, product_id);
