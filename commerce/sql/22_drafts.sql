-- Admin draft orders for the market schema. Apply after 01_catalog.sql, which owns the catalog a
-- draft is priced against. As in the other migrations here, everything is qualified and the
-- search_path is pinned, and no grants are declared: provisioning decides which logins reach these
-- tables.

SET search_path = market, pg_catalog;

-- One row per draft an operator opens for a customer. id is issued by market.drafts and never
-- rewritten, so a draft stays addressable whichever way it is settled later. subject is the customer
-- the draft is written for and not the operator who wrote it: no column here names the actor, and the
-- audit and outbox rows a draft eventually produces are what record who did it.
--
-- items is the priced snapshot market.drafts.create writes — one object per line with the sku, the title
-- and the unit price the catalog held at that moment, and the quantity. The total is a column because the
-- list read answers in bulk, and keeping it here means a reader never re-adds a snapshot the tenant may
-- have edited by hand. Both are settled by that one statement, which resolves every sku through the
-- tenant's own catalog, so a draft cannot carry another tenant's product, an unlisted sku, or a price the
-- request supplied.
--
-- No FK to market.products: a draft is a record of what was agreed, and it has to read back after the
-- product it names is delisted. No FK to market.customers either: a draft is exactly the order a customer
-- who has never shopped is written against, so the profile is not a precondition of the row.
CREATE TABLE market.drafts (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    subject    text   NOT NULL,
    status     text   NOT NULL DEFAULT 'open'
             CHECK (status IN ('open', 'completed', 'cancelled')),
    items      jsonb  NOT NULL,
    subtotal   bigint NOT NULL CHECK (subtotal >= 0),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    -- The bounds the module checks on the wire, held here too so a row written by any other route is still
    -- a draft with lines on it: at least one, and no more than the window market.drafts.list reads. A
    -- quantity inside items is bounded by market.drafts.parse, which is where the number is read. The CASE
    -- is what orders the two tests, since an expression CHECK cannot assume AND short-circuits and
    -- jsonb_array_length raises on a value that is not an array at all.
    CHECK (CASE WHEN jsonb_typeof(items) = 'array'
                THEN jsonb_array_length(items) BETWEEN 1 AND 20
                ELSE false END)
);

-- Drafts are read as the operator's newest-first list, which is the one access path that is not the primary
-- key, as market.claims and market.audit each have theirs.
CREATE INDEX drafts_recent_idx ON market.drafts (tenant, created_at DESC, id);
