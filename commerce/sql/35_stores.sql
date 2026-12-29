-- Store configuration for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; no other file is a prerequisite, because nothing here reads a catalog row, so a tenant
-- can name the stores it runs before it publishes a product. 27_store.sql is unrelated: it widens carts. As
-- in the other migrations, everything is qualified and no grants are declared: provisioning decides which
-- logins reach these tables. The number only fills the gap left before 36_taxrates.sql, since files are applied
-- in filename order and an applied file is never renumbered.

SET search_path = market, pg_catalog;

-- One row per storefront an admin configures. id is the handle market.stores.get takes, so the pair is the key
-- every read goes through and one handle means one store per tenant rather than one across the market.
--
-- country and currency are the defaults a checkout reads when it has nothing more specific: the destination
-- market.region prices a shipment against and the currency the money and tax writers scale. Both are matched
-- by deleting the alphabet rather than by pattern under the database collation, so a code cannot be faked by a
-- multi-byte character and an accented letter cannot pass for a range member. The widths are the ones
-- market.channels and market.zones already assume.
--
-- active is the switch an admin throws without deleting anything: a closed store keeps its handle, so the
-- orders already placed against it still resolve, and a listing can show what is paused beside what is open.
--
-- The text bounds mirror the ones [[market.stores.parse]] applies, as market.locations does, so a write that
-- reached this table without going through the registry still cannot register a handle no path can name or a
-- label no listing can carry. They count octets rather than characters because the parser bounds bytes. The
-- pattern closes on \Z rather than $ because $ is satisfied before a newline at the end of the string, and the
-- scan in valid_id refuses that byte; a stored handle is read back into a path and a response, so it has to end
-- where the last accepted character ends.
--
-- updated_at defaults so a row created outside the registry still reads back with both stamps, and
-- market.stores.update restamps it on every write. Nothing is unique beside the key: two stores may share a
-- label, a destination or a currency, since every read goes through the handle.
CREATE TABLE market.stores (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    country    text    NOT NULL,
    currency   text    NOT NULL,
    active     boolean NOT NULL DEFAULT true,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 256),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}\Z' AND currency COLLATE "C" ~ '^[a-z]{3}\Z')
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in handle
-- order, and get and update both address one row through the pair, so the registry needs no second index. No
-- catalog, channel or zone hangs off these rows yet; a store's own payment and shipping configuration waits for
-- the writers that quote with it.
