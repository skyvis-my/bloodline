-- Customer profiles for the market tenant model. Apply after 01_catalog.sql, which creates the schema.
-- 02_orders.sql is not a prerequisite: a profile exists before the first cart and has to outlive every
-- one of them, so this table copies the identity pair instead of referencing it. No grants are declared
-- here: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per shopper, not per cart or per address. The key is the pair the identity hook returns, so
-- every statement carries both and a read or a write can only name the caller's own profile. Email is
-- required because it is what a quote is priced with; the names and the dial string stay NULL when
-- cleared, which is how the writer spells absence, and their length caps stay with the writer, as
-- market.addresses shows. No unique email: two subjects may claim one address, and the registering write
-- conflicts on its key alone, so a second constraint here would read back as the same shopper returning.
-- Both stamps default, so a profile write names only the six fields a shopper owns and still lands on a
-- clock the storefront reads back.
CREATE TABLE market.customers (
    tenant     text   NOT NULL,
    subject    text   NOT NULL,
    email      text   NOT NULL,
    first_name text,
    last_name  text,
    phone      text,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, subject),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(email) <> '')
);
