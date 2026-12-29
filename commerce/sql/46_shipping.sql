-- Shipping options for the market tenant model. Apply after 01_catalog.sql, which creates the market schema
-- pinned below; 02_orders.sql is not a prerequisite, because no column here names a cart, an order or a
-- product. As in the other migrations, everything is qualified and no grants are declared: provisioning
-- decides which logins reach these tables. The number only places this file after the ones already in the
-- directory, since they are applied in filename order and an applied file is never renumbered; the numbering is
-- not contiguous, and the gap ahead of it belongs to migrations that claim it first.

SET search_path = market, pg_catalog;

-- Where a tenant will carry a parcel, one row per handle. id is the handle market.shippingadmin.get takes, so
-- the pair is the key every read goes through and one handle means one option per tenant rather than one across
-- the store.
--
-- country and currency are the destination and money the fee is quoted in, spelled the way market.region
-- accepts them, and amount is the flat fee in that currency's minor unit. The store payload market.options
-- renders is the same triple under the names a buyer sees: id, amount and country_code.
--
-- The text bounds mirror the ones [[market.shippingadmin.parse]] applies, as market.locations and
-- market.shippingtypes do, so a write that reached this table without going through the registry still cannot
-- register a handle no path can name or a label no listing can carry. They count octets rather than characters
-- because the parser bounds bytes. The handle pattern closes on \Z rather than $ because $ is satisfied before a
-- newline at the end of the string, and the scan in valid_id refuses that byte; a stored handle is read back
-- into a path and a response, so it has to end where the last accepted character ends. Both patterns are
-- applied under the C collation because a range in the database collation can admit an accented letter, which
-- is neither a handle nor a code.
--
-- amount carries the same ceiling the catalog puts on a unit price, so a fee is a number an order line could
-- also reach and one total cannot overflow past the range the pricing writer works in.
--
-- Nothing is unique beside the key, and that is the difference between this table and market.zones: two options
-- may serve one destination at two fees, because ground and air to the same country are both answers a buyer
-- can choose. What distinguishes them is the handle, which every read goes through.
--
-- updated_at defaults so a row created outside the registry still reads back with both stamps, and
-- market.shippingadmin.update restamps it on every write.
CREATE TABLE market.shipping_options (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    country    text    NOT NULL,
    currency   text    NOT NULL,
    amount     bigint  NOT NULL CHECK (amount BETWEEN 0 AND 100000000),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(name) BETWEEN 1 AND 256),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}\Z' AND currency COLLATE "C" ~ '^[a-z]{3}\Z')
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in handle
-- order, and update and remove both address one row through the pair, so the registry needs no second index. No
-- cart, order or parcel references these rows yet, and no free-shipping threshold hangs off them: the waiver a
-- cart total earns stays in market.shipping.quote until a writer starts resolving options here.
