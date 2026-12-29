-- Locale registry for the market tenants. Apply after 01_catalog.sql, which creates the market
-- schema. Like the other migrations this one declares no grants: provisioning decides which
-- logins reach these tables.

SET search_path = market, pg_catalog;

-- Which locales a tenant serves, one tag per row. The tag is held in the single spelling market.locales
-- accepts, so (tenant, locale) is the identity of an entry and no surrogate key is needed to talk about one.
-- The CHECK repeats that grammar at the boundary: a row written by another login, or by a later migration,
-- cannot enter a second spelling of a locale the tenant already serves.
--
-- There is no default column and no per-locale currency or delivery setting. A fallback is the
-- storefront's decision, not a fact about the registry, and the store still prices in one region and one
-- currency per configured application (see market.shipping.Rate and Store.currency).
CREATE TABLE market.locales (
    tenant text NOT NULL,
    locale text NOT NULL,
    PRIMARY KEY (tenant, locale),
    CHECK (btrim(tenant) <> ''),
    -- A regex range is read under the collation of the pattern, so "C" pins these ranges to the ASCII
    -- letters the grammar names whatever collation the cluster was initialised with.
    CHECK (locale ~ '^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2}|-[0-9]{3})?$' COLLATE "C")
);

-- The primary key leads with tenant and orders by locale within it, which is the access path list() reads
-- over the handful of tags a tenant carries, so the registry needs no second index.
