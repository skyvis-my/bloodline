-- Price preferences for the market tenant model. Apply after 01_catalog.sql, which creates the market schema
-- pinned below; no other file is a prerequisite, because no column here reads a cart, an order, a product or a
-- price row, so a tenant can state how it wants to quote before it files a single list. 16_pricelists.sql owns
-- the handle recorded below, and it is deliberately not referenced here. As in the other migrations, everything
-- is qualified and no grants are declared: provisioning decides which logins reach these tables. The number
-- only fills the gap left before 44_edits.sql, since files are applied in filename order and an applied file is
-- never renumbered.

SET search_path = market, pg_catalog;

-- One row per preference an admin registers. id is the handle market.pricingprefs.get, update and remove take,
-- so the pair is the key every read goes through and one handle means one preference per tenant rather than one
-- across the store.
--
-- currency is the money a quote is expressed in and pricelist_id is the handle of the list it is read from, in
-- the same spelling market.pricelists files. Both patterns are applied under the C collation and closed on \Z
-- rather than $ because $ is satisfied before a trailing newline, which the parser never accepts: a stored handle
-- is read back into a path and a response, so it has to end where the last accepted character ends. currency is
-- also measured in octets, so a multi-byte character cannot fill a three-letter code.
--
-- pricelist_id records a handle rather than a key into market.pricelists on purpose. An admin sets the
-- preference a store opens with and files the list afterwards, so a foreign key would refuse the first write of
-- the pair in the order an operator naturally makes it; and 16_pricelists.sql answers retirement for its own
-- prices by cascading, a decision nothing here has a reader to make yet, since no writer removes a preference to
-- price a line. What a stale handle means belongs to the resolver that reads these rows, and that reader does not
-- exist yet. The bound is the one the list registry puts on its own handle, so no accepted value names a key
-- nothing could ever file.
--
-- tax_included is a display decision rather than a rate: it says whether the number a shopper is shown already
-- carries the tax market.taxrates charges, so the same quote reads gross in one market and net in another. The
-- rate itself stays with the zone and the rate registry, so this row cannot disagree with either about what to
-- charge.
--
-- The text bounds mirror the ones market.pricingprefs.parse applies, as market.locations does, so a write that
-- reached this table without going through the registry still cannot register a handle no path can name or a
-- label no listing can carry. They count octets rather than characters because the parser bounds bytes.
--
-- updated_at defaults so a row created outside the registry still reads back with both stamps, and
-- market.pricingprefs.update restamps it on every write. Nothing is unique beside the key: two preferences may
-- name the same currency or the same list, since every read goes through the handle and choosing between
-- overlapping preferences belongs to the resolver, not to a constraint that would refuse the second opinion.
CREATE TABLE market.price_preferences (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    name          text    NOT NULL,
    currency      text    NOT NULL,
    pricelist_id  text    NOT NULL,
    tax_included  boolean NOT NULL DEFAULT false,
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> '' AND btrim(pricelist_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 256
           AND octet_length(pricelist_id) BETWEEN 1 AND 64),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'
           AND pricelist_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (octet_length(currency) = 3 AND currency COLLATE "C" ~ '^[a-z]{3}\Z')
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in handle
-- order, and get, update and remove all address one row through the pair, so the registry needs no second index.
-- No order, quote or price hangs off these rows yet; the resolver that reads a preference to price a line waits
-- for the writer that fills it in.
