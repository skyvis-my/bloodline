-- Admin notes for the market tenant model. Apply after 01_catalog.sql, which creates the market schema
-- pinned below; no column here names an order, a cart or a product, so a note can be posted before the
-- first one exists and survives the row it was written beside. As in the other migrations, everything is
-- qualified and no grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per note an operator posted. id is the handle market.notes.get and .remove take, so the pair is
-- the key every read goes through and one handle means one note per tenant rather than one across the
-- store. The widths restate the parser's own bounds at the boundary, as market.locations does, so a write
-- that reached this table without going through market.notes.create still cannot register a handle no path
-- can name or a note no listing can carry. They count octets rather than characters because the parser
-- bounds bytes.
--
-- author is the name an operator types, not a credential: it says who signed the note, and nothing here
-- checks it against the token that posted it. content is the note itself, bounded the way market.claims
-- bounds its note.
--
-- updated_at is written by market.notes.update. It starts equal to created_at because Postgres fills both
-- defaults in one statement, and a listing that sorts on created_at is unchanged by a rewrite.
--
-- Nothing is unique beside the key: two operators may post the same words, and a note refers to no other
-- row, so a second constraint would only slow the writer.
CREATE TABLE market.notes (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    author     text    NOT NULL,
    content    text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(author) <> '' AND btrim(content) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(author) BETWEEN 1 AND 256
        AND octet_length(content) BETWEEN 1 AND 1024)
);

-- Notes accumulate against a tenant for as long as staff read it, so the list is a window and not the
-- whole thread. The primary key answers a lookup by id and nothing else; without this access path every
-- list read sorts the tenant's history, as market.notifications argues.
CREATE INDEX notes_recent_idx ON market.notes (tenant, created_at DESC, id DESC);
