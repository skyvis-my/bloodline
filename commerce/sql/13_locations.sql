-- Stock locations for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; 02_orders.sql is not a prerequisite, because no column here names a cart, an order
-- or a product. As in the other migrations, everything is qualified and no grants are declared:
-- provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- Where a tenant keeps stock. id is the handle market.locations.get takes, so the pair is the key every
-- read goes through and one handle means one location per tenant rather than one across the store. The
-- widths restate the parser's own bounds at the boundary, as market.zones does, so a write that reached
-- this table without going through market.locations.create still cannot register a handle no path can name
-- or a label no listing can carry. They count octets rather than characters because the parser bounds
-- bytes, and a name another login wrote has to clear the same ceiling to reach one response.
--
-- country is the destination the location ships from, in the two-letter lowercase spelling market.region
-- accepts. [a-z] is applied under the C collation because a range in the database collation can admit an
-- accented letter, which is not a country code.
--
-- Nothing is unique beside the key: two warehouses may share a name, since every read goes through the
-- handle, and a location serves any number of products, so a second index would only slow the writer.
--
-- This is a registry, not a stock ledger. No quantity is held against a row yet, nothing references these
-- pairs, and deleting a location cannot orphan an order. Per-location counts belong to a later migration
-- and to the inventory writer that fills them.
CREATE TABLE market.locations (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    country    text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 512),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$')
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- handle order, so the registry needs no second index.
