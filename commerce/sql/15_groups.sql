-- Customer groups for the market schema: a tenant-owned name over a set of customer
-- subjects. Apply after 01_catalog.sql, which creates the schema these tables land in.
-- Membership is a row rather than a jsonb array on the group, because the pair
-- (tenant, group_id, subject) is what a lookup keys on and a primary key is the only place
-- that set is settled without reading the group first. No grants are declared here:
-- provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- A group carries nothing but its name. Two tenants may give the same name to different
-- groups, so the name is not keyed; the writer that wants a unique one is the application.
-- The text bounds mirror the ones market.groups.parse applies and are measured in characters,
-- so every name the module accepts fits: the database holds them so a writer that skips the
-- module cannot grow a row past what a listing reads back.
CREATE TABLE market.groups (
    tenant text NOT NULL,
    id     text NOT NULL,
    name   text NOT NULL,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (btrim(name) <> '' AND length(name) <= 200)
);

-- One row per member. subject names a customer the same way market.carts.subject does, and
-- there is no foreign key to carts on purpose: a customer with no cart is still a member,
-- and a member stays when the carts they made are deleted. The key leads with the group, so
-- reading a group's members and cascading its deletion both walk the primary key, and the pair
-- is the bound on membership: one row per subject per group, never a second spelling of it.
CREATE TABLE market.group_members (
    tenant   text NOT NULL,
    group_id text NOT NULL,
    subject  text NOT NULL CHECK (length(subject) <= 64),
    PRIMARY KEY (tenant, group_id, subject),
    CHECK (btrim(tenant) <> '' AND btrim(group_id) <> '' AND btrim(subject) <> ''),
    FOREIGN KEY (tenant, group_id) REFERENCES market.groups(tenant, id) ON DELETE CASCADE
);
