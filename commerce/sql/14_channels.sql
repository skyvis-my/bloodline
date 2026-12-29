-- Sales channel registry for the market schema. Apply after 01_catalog.sql, which creates the market
-- schema itself; nothing here reads a catalog row, so a tenant can register the places it sells before
-- it publishes a product. No grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per channel a tenant sells through. The id is chosen by the tenant and is addressed in one path
-- segment, so (tenant, id) is both the identity and the whole read path: the primary key leads with tenant,
-- which also carries a registry listed in id order. No second index.
--
-- kind is the contract between the two files. market.channels accepts exactly these values in parse and
-- this CHECK repeats the list, so a row written outside the registry cannot invent a fifth one; adding a
-- kind is a change in both places.
--
-- currency is measured in bytes and matched by deleting the alphabet rather than by pattern, so a
-- three-letter code cannot be faked by a multi-byte character and the check cannot shift meaning under a
-- different lc_ctype. The width is the one market.region and the store settings already assume.
--
-- The text bounds mirror the ones [[market.channels.parse]] applies; the database holds them so a writer
-- that skips the registry cannot grow a row past what a listing reads back.
CREATE TABLE market.channels (
    tenant     text    NOT NULL,
    id         text    NOT NULL CHECK (length(id) <= 64),
    name       text    NOT NULL CHECK (length(name) <= 256),
    kind       text    NOT NULL
             CHECK (kind IN ('online', 'retail', 'wholesale', 'marketplace')),
    currency   text    NOT NULL
             CHECK (octet_length(currency) = 3
                AND translate(currency, 'abcdefghijklmnopqrstuvwxyz', '') = ''),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> '')
);
