-- Region registry for the market tenant model. Apply after 01_catalog.sql, which creates the market schema
-- pinned below; no other migration is a prerequisite, because nothing here names a cart, an order, a product
-- or a zone. As in the other migrations, everything is qualified and no grants are declared: provisioning
-- decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per region an operator maintains. The handle is chosen by the tenant and addressed in one path
-- segment, so (tenant, id) is both the identity and the whole read path: every statement in
-- market.regionsadmin searches the pair, list() reads in the order the primary key already gives, and one
-- handle means one region per tenant rather than one across the store. No second index.
--
-- The text bounds restate the ones market.regionsadmin applies, so a writer that skips the registry cannot
-- grow a row past what a listing reads back. They count octets rather than characters because the parser
-- bounds bytes, and a label another login wrote has to clear the same ceiling to reach one response. A
-- region's id is additionally checked for spelling: it is the one column a path is built from, and a range
-- under the C collation keeps a value written outside the registry nameable in a URL.
--
-- country and currency are the pair market.region.valid accepts, matched by pattern under the C collation
-- because a range in the database collation can admit an accented letter, which is neither a country code nor
-- a currency code. Unlike market.zones, no pair is unique: this registry is what an operator keeps, and the
-- store-facing page is derived from the delivery configuration rather than read from here, so nothing needs a
-- destination to resolve to exactly one row. Two regions may name the same country in the same money.
--
-- tax_bps is basis points per whole. The ceiling charges a line back unchanged, the same closed range
-- market.tax.calculate accepts and market.config restates. bigint rather than integer because a rate is
-- carried in the same type a money amount is, and the column is read into an unsigned application value.
--
-- Nothing references these rows: removing one cannot orphan an order, which is why removal here is a single
-- statement rather than a workflow. Per-region rates for a destination belong to a later migration and to the
-- quoting writer that reads them.
CREATE TABLE market.regions (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    country    text    NOT NULL,
    currency   text    NOT NULL,
    tax_bps    bigint  NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 512),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$' AND currency COLLATE "C" ~ '^[a-z]{3}$'),
    CHECK (tax_bps BETWEEN 0 AND 10000)
);

-- The primary key leads with tenant and orders by id within it, which is the access path both list() and the
-- single-row get(), update() and remove() searches run through, so the registry needs no second index.
