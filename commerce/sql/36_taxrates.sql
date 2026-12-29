-- Tax rates for the market tenant model. Apply after 01_catalog.sql, which creates the market schema pinned
-- below; no other migration is a prerequisite, because no column here names a cart, an order, a product or a
-- zone row. As in the other migrations, everything is qualified and no grants are declared: provisioning
-- decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- Where a tenant prices tax. id is the handle market.taxrates.get, update and remove take, so the pair is the
-- key every read goes through and one handle means one rate per tenant rather than one across the store. The
-- widths restate the parser's own bounds at the boundary, as market.locations does, so a write that reached
-- this table without going through market.taxrates.create still cannot register a handle no path can name or
-- a label no listing can carry. They count octets rather than characters because the parser bounds bytes, and
-- a name another login wrote has to clear the same ceiling to reach one response.
--
-- code is the classification a rate is grouped under, such as standard or reduced. It is bounded and spelled
-- like a handle because an operator reads it back beside the label rather than addressing a row by it.
-- country is the destination the rate is offered for, in the two-letter lowercase spelling market.region
-- accepts. Both ranges are applied under the C collation because a range in the database collation can admit
-- an accented letter, which is neither a classification nor a country code.
--
-- rate is basis points per whole, the same closed range market.tax.calculate accepts: a rate at the ceiling
-- charges a line back unchanged and one at the floor charges nothing. bigint is what market.zones and the
-- campaign and price-rule tables already hold a rate in, so one number shape carries every rate the store
-- quotes rather than a second spelling that has to be reconciled at read time.
--
-- Nothing is unique beside the key. Two rows may offer the same destination under the same classification,
-- because this is a registry of definitions rather than the answer to a quote: market.zones is the table a
-- quote resolves a destination against and it holds one row per pair. A second rate an operator files is a
-- variant they can read back and correct, not a conflict to refuse here, and refusing it would only hide the
-- disagreement until something tried to choose between the two.
--
-- This is a registry, not a tax ledger. No line is priced against a row yet and nothing references these
-- pairs, so deleting a rate cannot orphan an order.
CREATE TABLE market.taxrates (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    code       text    NOT NULL,
    country    text    NOT NULL,
    rate       bigint  NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> '' AND btrim(code) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 512
           AND octet_length(code) BETWEEN 1 AND 64),
    CHECK (code COLLATE "C" ~ '^[a-z0-9_-]+$' AND country COLLATE "C" ~ '^[a-z]{2}$'),
    CHECK (rate BETWEEN 0 AND 10000)
);

-- The primary key leads with tenant and orders by id within it, which is the access path get, update and
-- remove take and the whole registry list() reads. Ordering a listing by destination rather than by handle is
-- a sort over the rows that survive the tenant filter, and a registry one admin curates is small enough that
-- it needs no second index.
