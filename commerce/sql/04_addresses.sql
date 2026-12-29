-- Customer addresses for the market tenant model. Apply after 01_catalog.sql, which creates the schema
-- pinned below. Neither 02_orders.sql nor 03_customers.sql is a prerequisite: an address belongs to the pair
-- the identity hook returns rather than to the profile row, so this table copies the pair the way
-- market.orders does and a saved address outlives a cleared profile. No grants are declared here:
-- provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per address a customer saved. Every statement carries tenant and subject, so a row is only
-- reachable through its owner: two customers may hold the same recipient, the same street line and the same
-- postal code, and neither reads nor overwrites the other's copy. The writer generates the id, so it names
-- one row within a tenant and that pair is the key; no read goes by id alone.
--
-- line2, state and phone are NOT NULL and empty means absent, which is how the writer spells a line the
-- customer skipped, so a read hands back the shape it was given. The widths restate market.addresses.parse
-- at the boundary, as market.locations does: a row written by some other login still cannot carry a street
-- line no card can render. They count octets because the parser bounds bytes.
--
-- country is the destination the checkout prices against, in the two-letter lowercase spelling
-- market.region takes. [a-z] is applied under the C collation because a range in the database collation can
-- admit an accented letter, which is not a country code.
--
-- Both stamps default, so a write names only the lines a customer owns and still lands on a clock the
-- storefront reads back. Nothing else is unique beside the key: a customer may save two rows that differ in
-- no line at all, and the second is a duplicate they can see and delete, not a conflict to refuse.
CREATE TABLE market.addresses (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    subject    text   NOT NULL,
    name       text   NOT NULL,
    line1      text   NOT NULL,
    line2      text   NOT NULL,
    city       text   NOT NULL,
    state      text   NOT NULL,
    postal     text   NOT NULL,
    country    text   NOT NULL,
    phone      text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    CHECK (btrim(name) <> '' AND btrim(line1) <> '' AND btrim(city) <> '' AND btrim(postal) <> ''),
    CHECK (octet_length(name) BETWEEN 1 AND 256 AND octet_length(line1) BETWEEN 1 AND 256
        AND octet_length(line2) BETWEEN 0 AND 256 AND octet_length(city) BETWEEN 1 AND 128
        AND octet_length(state) BETWEEN 0 AND 128 AND octet_length(postal) BETWEEN 1 AND 32
        AND octet_length(phone) BETWEEN 0 AND 32),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$')
);

-- The key serves a write to one address the caller already names. A customer reads the whole book, in id
-- order, and that is the only other way in, so the pair leads the index with the ordering column behind it.
CREATE INDEX addresses_subject_idx ON market.addresses (tenant, subject, id);
