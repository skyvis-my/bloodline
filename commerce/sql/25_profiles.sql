-- Shipping profiles for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; 02_orders.sql is not a prerequisite, because no column here names a cart, an order
-- or a product. As in the other migrations, everything is qualified and no grants are declared:
-- provisioning decides which logins reach these tables. The number only places this file after the ones
-- already in the directory, since they are applied in filename order and an applied file is never
-- renumbered.

SET search_path = market, pg_catalog;

-- Where a tenant's operator offers delivery, one row per handle, replacing the single rate a market.Store
-- is built with. The columns are that rate's own domain (a destination, a flat fee, and the order total at
-- or above which the fee is waived, zero disabling the waiver) plus the currency the fee is charged in, so
-- one profile stands in for the store's paired delivery rate and currency instead of two settings that can
-- disagree. id is the handle market.profiles.get takes, so an order's recorded delivery token names one row
-- per tenant rather than one across the store.
--
-- The checks restate the bounds the parser refuses before it writes, as market.zones and market.locations
-- do, so a write that reached this table without going through market.profiles.create still cannot register
-- a destination no quote could match or a fee the cart's arithmetic would have to distrust. [a-z] is applied
-- under the C collation because a range in the database collation can admit an accented letter, which is
-- neither a country code nor a currency code. The patterns close on \Z rather than $ because $ is satisfied
-- before a newline at the end of the string, and the scan in named() refuses that byte; a stored handle is
-- read back into a path and a response, so it has to end where the last accepted character ends.
--
-- Nothing is unique beside the key. Two profiles may serve one destination at one currency, which is the
-- point of offering a list, so unlike the tax zone table, which a quote resolves by the pair and therefore
-- pins, this one leaves the choice of rate to the caller. The fee and the threshold are both capped at the
-- catalog's ceiling on one unit price: a threshold past it could never be reached by a cart the catalog
-- produces, and free_at already has one spelling for a waiver that never applies.
CREATE TABLE market.shipping_profiles (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    country  text   NOT NULL,
    currency text   NOT NULL,
    fee      bigint NOT NULL,
    free_at  bigint NOT NULL,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]{1,64}\Z'),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}\Z'),
    CHECK (currency COLLATE "C" ~ '^[a-z]{3}\Z'),
    CHECK (fee BETWEEN 0 AND 100000000),
    CHECK (free_at BETWEEN 0 AND 100000000)
);

-- A handle is the only address one profile has, and list() filters on tenant, which the key leads with, so the
-- registry needs no second index. Listing sorts the few rows that come back into destination order instead of
-- returning them in handle order, and no read reaches these rows by destination yet; an access path for that
-- waits for the writer that needs it.
