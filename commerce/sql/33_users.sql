-- Admin user accounts for the market tenant model, the directory an operator lists before granting a
-- change. Apply after 01_catalog.sql, which creates the market schema pinned below; no other migration is
-- a prerequisite, because no column here names a cart, an order or a product, and the table is read on its
-- own keys. Migrations are applied in filename order, so this one lands whatever sits between 27 and 33
-- first. As in the other migrations, everything is qualified and no grants are declared: provisioning
-- decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- Who may act on a tenant's store rather than shop in it. id is the handle market.users.get takes, so the
-- pair is the key every read goes through and one handle means one account per tenant rather than one
-- across the store. A login may hold the same handle under two tenants and be two different people.
--
-- The widths restate the writer's own bounds at the boundary, as market.locations does, so a row another
-- login wrote still cannot carry a handle no path can name or an address no response can hold. They count
-- octets rather than characters because the writer bounds bytes. first_name and last_name stay NULL when
-- cleared, which is how the writer spells absence, so their caps are written as implications rather than a
-- floor of one.
--
-- role is the free handle Medusa's admin directory carries, not a key into a roles table this schema does
-- not have yet. [a-z0-9_-] is applied under the C collation because a range in the database collation can
-- admit an accented letter, which is not a role name. Nothing here decides what a role may do; the identity
-- hook still answers the admin flag, and a row is only as privileged as that hook reads it.
--
-- No unique email, on purpose. The directory keys on the pair market.users takes, two logins may be served
-- by one mailbox, and a create that conflicts on the address would surface as a driver error rather than the
-- .Conflict the handle already answers with. A per-tenant mailbox index belongs with the login flow that
-- needs to resolve one.
--
-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- handle order, so the directory needs no second index.
CREATE TABLE market.users (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    email      text    NOT NULL,
    first_name text,
    last_name  text,
    role       text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(email) <> '' AND btrim(role) <> ''),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]{1,64}$'),
    CHECK (role COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}$'),
    CHECK (octet_length(email) BETWEEN 1 AND 254 AND email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    CHECK (first_name IS NULL OR (btrim(first_name) <> '' AND octet_length(first_name) <= 128)),
    CHECK (last_name IS NULL OR (btrim(last_name) <> '' AND octet_length(last_name) <= 128))
);
