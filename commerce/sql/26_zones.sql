-- Tax zones for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; 02_orders.sql is not a prerequisite, because no column here names a cart,
-- an order or a product. As in the other migrations, everything is qualified and no grants are
-- declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per destination an admin taxes. A rate is read as the answer for one (country, currency)
-- pair, and the id is the handle an operator uses to correct it, so the pair is unique and the id is
-- the key. Two rows for the same pair would leave a quote with no way to choose between them.
CREATE TABLE market.zones (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    name     text   NOT NULL,
    country  text   NOT NULL,
    currency text   NOT NULL,
    rate     bigint NOT NULL,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, country, currency),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (length(id) BETWEEN 1 AND 64 AND length(name) BETWEEN 1 AND 512),
    -- The code widths and the lowercase spelling mirror market.region.valid, so a row the application
    -- can name is a row the schema accepts. [a-z] is applied under the C collation because a range in
    -- the database collation can admit an accented letter, which is not a country code.
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$' AND currency COLLATE "C" ~ '^[a-z]{3}$'),
    -- Basis points per whole. The ceiling charges a line back unchanged, the same closed range
    -- market.tax.calculate accepts.
    CHECK (rate BETWEEN 0 AND 10000)
);

-- No extra index: the list read filters on tenant, which both keys lead with, and a tenant holds one
-- row per destination it prices, so the sort over the surviving rows is not worth an access path of its
-- own. The quote-time lookup by (tenant, country) is served by the unique key.
