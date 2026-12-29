-- Promotion code registry for the market tenant model. One row per code an admin has filed, carrying the three
-- numbers market.promotion.discount takes and whether the code may still be redeemed. Apply after
-- 01_catalog.sql, which creates the market schema; no row here references another table, so the migration is
-- otherwise self-contained. Everything is qualified and the search_path is pinned, so a stray public schema on
-- the migration login cannot redirect a write. No grants are declared: provisioning decides which logins reach
-- these tables.

SET search_path = market, pg_catalog;

-- id is the code a buyer quotes at checkout, so (tenant, id) is the key every read goes through and there is no
-- separate code column free to drift from the key that finds it. Codes are unique per tenant and not across
-- tenants: two shops filing SAVE10 is the same isolation the catalog already assumes.
--
-- rate_bps is bounded by market.promotion.BASIS_POINTS, the denominator the engine divides by: 10000 is the
-- whole line, so a larger rate is a rule that cannot be honored rather than a bigger discount. A cap of zero is
-- the engine's spelling for "no ceiling", so it has to stay storable and is only required to be non-negative.
-- minimum and cap are money, and market.pricerules holds both to the ceiling market.catalog puts on a unit
-- price, so no accepted value can overflow the signed column it lands in. Both bounds are restated in the
-- parser, so a write that reached this table without going through it still cannot register a rule that
-- discounts an order below zero.
CREATE TABLE market.price_rules (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    rate_bps   bigint NOT NULL CHECK (rate_bps BETWEEN 0 AND 10000),
    minimum    bigint NOT NULL DEFAULT 0 CHECK (minimum >= 0),
    cap        bigint NOT NULL DEFAULT 0 CHECK (cap >= 0),
    active     boolean NOT NULL DEFAULT true,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    -- The key is matched byte for byte against the coupon a buyer sent, so a row whose key needed quoting or
    -- rewriting to be filed is a row nothing can read back. market.pricerules enforces this on the write; this
    -- is the backstop for a row that arrives by another route.
    CHECK (id ~ '^[A-Za-z0-9_-]{1,32}$')
);

-- The primary key leads with tenant, and the only reads are one code within a tenant and one tenant's codes in
-- id order, so the key serves both and no second access path is warranted.
