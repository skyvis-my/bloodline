-- Refund reasons for the market tenant model. Apply after 01_catalog.sql, which creates the market schema
-- pinned below; 23_refunds.sql is not a prerequisite, because its reason column is the operator's own note
-- and no foreign key here names it. As in the other migrations, everything is qualified and no grants are
-- declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- Where a refund explains itself. id is the code market.refundreasons.get takes and the handle a refund
-- quotes, so the pair is the key every read goes through and one code means one reason per tenant rather
-- than one across the store. The widths restate the parser's own bounds at the boundary, as market.locations
-- does, so a write that reached this table without going through market.refundreasons.create still cannot
-- file a code no path can name or a label no listing can carry. They count octets rather than characters
-- because the parser bounds bytes, and a label another login wrote has to clear the same ceiling to reach
-- one response.
--
-- Nothing is unique beside the key. Two codes may carry the same wording — one tenant files the same
-- complaint under two handles to keep two refund policies apart — and every read goes through the code, so
-- a duplicate label is a listing an operator reads, not a row a reader has to choose between.
--
-- This is a menu, not a ledger. No refund points at these rows yet, so removing a reason cannot orphan one
-- and a refund already filed keeps its own note whatever happens here. updated_at is when the wording last
-- moved; created_at is when the code was filed.
CREATE TABLE market.refundreasons (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    label       text    NOT NULL,
    description text    NOT NULL DEFAULT '',
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(label) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(label) BETWEEN 1 AND 128
        AND octet_length(description) <= 1024),
    -- The code is written to be quoted, so it is a lowercase name and nothing a path or a query has to
    -- escape. [a-z] is applied under the C collation because a range in the database collation can admit an
    -- accented letter, which is not the same code to two readers.
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]+$')
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- code order, so the registry needs no second index.
