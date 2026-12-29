-- Product variants for the market tenant model. The only table here depends on
-- 01_catalog.sql, which owns market.products and the (tenant, id) pair a variant links its
-- SKU to; the number is its place in the migration series this schema is growing toward, so
-- it applies last and reads nothing that 01 or 02 add. No grants are declared: provisioning
-- decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per SKU a product sells. A variant is the thing a buyer can actually purchase: it
-- prices its own minor-unit amount, so a product's unit_price stays the price of the family
-- and this row decides what ordering one costs. options says how the variant differs from its
-- siblings ({"size":"s"}) and travels with it, because a storefront picks a variant by those
-- choices rather than by its identifier. An empty object is refused: a variant that states
-- nothing about itself duplicates its siblings instead of distinguishing them.
--
-- The key is (tenant, id) like every other table in this schema, so the seller names its
-- variants and re-posting the same name is a conflict rather than a second row. sku is unique
-- per tenant on top of that, which is what makes an SKU safe to link a cart line to: one
-- tenant cannot have two rows answering to the same SKU, under one product or across two.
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

-- Variants are read one product at a time, and the primary key leads with tenant and id, so
-- the product side needs its own access path. It is also what the FK check scans when a
-- product is removed, the same job lines_product_idx does for market.lines.
CREATE INDEX variants_product_idx ON market.variants (tenant, product_id);
