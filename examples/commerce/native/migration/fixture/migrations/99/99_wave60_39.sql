SET search_path = market, pg_catalog;

-- Wave 60 row 39: the attributes an inventory item carries beyond its stock.
--
-- The ledger keys an item on its product row, so `market.products` already answers for the id and
-- the unit of measure. It cannot carry the customs and dimension members too: `market.catalog_batch`
-- and the product reads serialize that row whole (`to_jsonb(p)`), so a new column there would appear
-- in every product document the catalog and variant suites compare. One row per item keeps the item
-- surface separate and gives the reads a single place to join.
--
-- Additive only: no column, constraint or row of an existing table or view changes. The foreign key
-- is the item's lifetime, so a removed product takes its attributes with it and `market.stock_levels`
-- keeps naming a product that the item routes filed.
CREATE TABLE market.inventory_items (
    tenant            text    NOT NULL,
    id                text    NOT NULL,
    title             text,
    description       text,
    origin_country    text,
    hs_code           text,
    mid_code          text,
    material          text,
    weight            numeric,
    length            numeric,
    height            numeric,
    width             numeric,
    requires_shipping boolean NOT NULL DEFAULT true,
    metadata          jsonb,
    created_at        timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, id) REFERENCES market.products(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64),
    CHECK (title IS NULL OR octet_length(title) BETWEEN 1 AND 512),
    CHECK (description IS NULL OR octet_length(description) BETWEEN 1 AND 4096),
    CHECK (origin_country IS NULL OR octet_length(origin_country) BETWEEN 1 AND 64),
    CHECK (hs_code IS NULL OR octet_length(hs_code) BETWEEN 1 AND 64),
    CHECK (mid_code IS NULL OR octet_length(mid_code) BETWEEN 1 AND 64),
    CHECK (material IS NULL OR octet_length(material) BETWEEN 1 AND 512),
    CHECK (weight IS NULL OR (weight BETWEEN 0 AND 1000000000 AND scale(weight) <= 9)),
    CHECK (length IS NULL OR (length BETWEEN 0 AND 1000000000 AND scale(length) <= 9)),
    CHECK (height IS NULL OR (height BETWEEN 0 AND 1000000000 AND scale(height) <= 9)),
    CHECK (width IS NULL OR (width BETWEEN 0 AND 1000000000 AND scale(width) <= 9)),
    CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object')
);
