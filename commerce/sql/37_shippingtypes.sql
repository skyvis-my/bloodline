-- Shipping option types for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; 02_orders.sql is not a prerequisite, because no column here names a cart, an order or
-- a product. As in the other migrations, everything is qualified and no grants are declared: provisioning
-- decides which logins reach these tables. The number only places this file after the ones already in the
-- directory, since they are applied in filename order and an applied file is never renumbered.

SET search_path = market, pg_catalog;

-- Where a tenant offers fulfilment, one row per handle. id is the handle market.shippingtypes.get takes, so
-- the pair is the key every read goes through and one handle means one type per tenant rather than one across
-- the store.
--
-- kind is the contract between the two files. market.shippingtypes accepts exactly these values in parse and
-- this CHECK repeats the list, so a row written outside the registry cannot invent a fourth one; adding a kind
-- is a change in both places.
--
-- The text bounds mirror the ones [[market.shippingtypes.parse]] applies, as market.locations and
-- market.channels do, so a write that reached this table without going through the registry still cannot
-- register a handle no path can name or a label no listing can carry. They count octets rather than
-- characters because the parser bounds bytes. The patterns close on \Z rather than $ because $ is satisfied
-- before a newline at the end of the string, and the scan in valid_id refuses that byte; a stored handle is
-- read back into a path and a response, so it has to end where the last accepted character ends. The class
-- is applied under the C collation because a range in the database collation can admit an accented letter,
-- which is not a handle.
--
-- updated_at defaults so a row created outside the registry still reads back with both stamps, and
-- market.shippingtypes.update restamps it on every write. Nothing is unique beside the key: two types may
-- share a label or a kind, since every read goes through the handle.
CREATE TABLE market.shippingtypes (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    kind       text    NOT NULL
             CHECK (kind IN ('delivery', 'pickup', 'return')),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(name) BETWEEN 1 AND 256),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z')
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- handle order, and update and remove both address one row through the pair, so the registry needs no second
-- index. No quantity, rate or zone hangs off these rows yet; a per-type price waits for the writer that
-- quotes with it.
