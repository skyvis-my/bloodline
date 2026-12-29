-- Staff invitations for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; nothing here reads a catalog, an order or a subject row, so a tenant can put
-- invitations out before it publishes a product. As in the other migrations, everything is qualified and
-- no grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per invitation a tenant has out. id is the handle market.invites.get, resend and remove take, so
-- the pair (tenant, id) is both the identity and the whole read path: the primary key leads with tenant and
-- orders by id within it, which is the order list() returns, and no second index is wanted.
--
-- The handle comes from the caller rather than the writer, the way market.locations and market.channels take
-- theirs, so a retried POST meets ON CONFLICT and reports a conflict instead of mailing twice. Nothing is
-- unique beside the pair: the same address may be invited under a second handle, and withdrawing either one
-- is market.invites.remove's job.
--
-- role is the contract between the two files. market.invites accepts exactly these values in parse and this
-- CHECK repeats the list, so a row written outside the registry cannot grant a seat no client recognises;
-- adding a seat is a change in both places.
--
-- The widths mirror the ones market.invites.parse applies. They count octets rather than characters because
-- the parser bounds bytes, and an address another login wrote has to clear the same ceiling to reach one
-- response. The pattern restates the shape the parser checks: one @, printable bytes either side, and a dot
-- inside the domain rather than at either end of it. It is the wider gate in one direction -- it says nothing
-- about bytes above the ASCII range, which the parser declines -- so a row that skipped the registry can hold
-- an address a client has to re-code rather than a row that names nothing.
--
-- sent_at is what market.invites.resend moves. created_at stays where the invitation first went out, so a
-- listing can tell a re-send from a first post even after the row has been posted again.
--
-- This is a registry of invitations, not a membership table. No row here is referenced by a subject, no seat
-- has been granted against it, and deleting one cannot orphan an account: the grant belongs to whoever redeems
-- the handle, and that table is not in this migration.
CREATE TABLE market.invites (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    email      text    NOT NULL,
    role       text    NOT NULL
             CHECK (role IN ('admin', 'staff', 'viewer')),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    sent_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(email) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(email) BETWEEN 1 AND 320),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]*$'),
    CHECK (email COLLATE "C" ~ '^[^@[:cntrl:][:space:]]+@[^@[:cntrl:][:space:]]+\.[^@[:cntrl:][:space:]]+$')
);
