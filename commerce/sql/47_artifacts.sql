-- Stored artifacts for the market tenant model: a small file's metadata and its text, in one row. Apply
-- after 01_catalog.sql, which creates the market schema pinned below; no other migration is a prerequisite,
-- because no column here names a cart, an order, a product or a location. As in the other migrations,
-- everything is qualified and no grants are declared: provisioning decides which logins reach this table.

SET search_path = market, pg_catalog;

-- One row per artifact. id is the handle market.artifacts.get and remove take, so the pair is the key every
-- read goes through and one handle means one artifact per tenant rather than one across the store. The widths
-- restate the parser's own bounds at the boundary, as market.locations does, so a row written by a login that
-- never passed through market.artifacts.create still cannot hold a handle no path can name or a field no
-- response can carry. They count octets rather than characters because the parser bounds octets.
--
-- id is constrained to one path segment. The class is applied under the C collation because a range in the
-- database collation can admit an accented letter, which is not a character a handle is spelled with. A class
-- cannot refuse a handle that is nothing but separators, which is what market.artifacts reads as a shape and
-- not a name; one is a legal handle either way, since an id only has to name exactly one row.
--
-- name is a label an operator reads back and never resolves, so a separator is refused here as well as in the
-- parser: a stored name that reads as a path would be metadata no reader could tell apart from a location.
--
-- size is not a claim about the content, it is the content's own width: market.artifacts.create writes
-- octet_length of the bound text, and the CHECK holds that relation on the row so a metadata column cannot
-- drift from the bytes it describes no matter which statement wrote them. A check that reads the row costs
-- one length scan, which is what the column would have cost to trust anyway.
--
-- content is text, so the server holds it as UTF-8 and refuses a byte sequence that is not, which is the
-- bound worth restating. Its shape (no control byte beside tab, newline and carriage return) is settled by
-- market.artifacts alone: a regex over 64 KiB on every write is a real cost, and the width above is what
-- keeps a response bounded. An empty content is a file with nothing in it, and it is kept.
--
-- media_type is checked for shape and not for sense. The expression is the grammar market.artifacts takes:
-- lowercase tokens either side of one slash, then any number of `; name=value` parameters with an optional
-- run of spaces after the semicolon and none inside the assignment. Nothing here says the bytes under a label
-- are that label; bloodline.check_image is where content is verified against a media type.
--
-- Nothing is unique beside the key: two artifacts may share a name, since every read goes through the handle.
-- No foreign keys, in either direction: an artifact describes itself, and whatever refers to one owns its own
-- link and its own lifetime, so removing a row cannot orphan anything this table knows about.
CREATE TABLE market.artifacts (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    media_type text    NOT NULL,
    size       bigint  NOT NULL,
    content    text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 256
        AND octet_length(media_type) BETWEEN 1 AND 128 AND octet_length(content) BETWEEN 0 AND 65536),
    CHECK (size BETWEEN 0 AND 65536 AND size = octet_length(content)),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]+$' AND
           name COLLATE "C" !~ '[/\\]' AND
           media_type COLLATE "C" ~
               '^[a-z0-9!#$%&''*+.^_|~-]+/[a-z0-9!#$%&''*+.^_|~-]+(; *[a-z0-9!#$%&''*+.^_|~-]+=[a-z0-9!#$%&''*+.^_|~:=A-Z-]+)*$')
);

-- The primary key leads with tenant and orders by id within it, which is what get, create and remove reach
-- through. The window market.artifacts.list reads is the one access path that is not the key, as market.drafts
-- and market.notifications each have theirs.
CREATE INDEX artifacts_recent_idx ON market.artifacts (tenant, created_at DESC, id);
