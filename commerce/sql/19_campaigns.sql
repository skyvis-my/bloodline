-- Promotion campaign registry for the market schema. Apply after 01_catalog.sql, which creates the schema
-- this file writes into; the rows themselves reference no other table, so the migration is otherwise
-- self-contained. Everything is qualified and the search_path is pinned, so a stray public schema on the
-- migration login cannot redirect a write. No grants are declared: provisioning decides which logins reach
-- these tables.

SET search_path = market, pg_catalog;

-- One row per campaign a tenant has put up. id is the code a buyer quotes at checkout, so (tenant, id) is the
-- key every read goes through and one code means one campaign per tenant rather than one per store. The
-- 10_000 on rate_bps is the basis-point denominator market.promotion.BASIS_POINTS, and cap and minimum are the
-- pair the discount engine already takes: the most a campaign may remove, and the goods value that has to
-- survive it. Both bounds are restated here as well as in the parser so a write that reached the table without
-- going through market.campaigns.create still cannot register a campaign that discounts an order below zero.
CREATE TABLE market.campaigns (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    title    text   NOT NULL,
    status   text   NOT NULL DEFAULT 'draft'
             CHECK (status IN ('draft', 'active', 'paused')),
    rate_bps bigint NOT NULL CHECK (rate_bps BETWEEN 0 AND 10000),
    cap      bigint NOT NULL DEFAULT 0 CHECK (cap >= 0),
    minimum  bigint NOT NULL DEFAULT 0 CHECK (minimum >= 0),
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(title) <> '')
);
