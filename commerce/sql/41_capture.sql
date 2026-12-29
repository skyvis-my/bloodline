-- Offline payment captures for the market schema. Apply after 07_payments.sql.
-- Nothing here changes what a payment session records: it adds the one fact an operator can
-- assert about a session without an issuer, which is that the money was said to have arrived.
-- What is depended on is market.payment_sessions and market.payment_collections from that
-- migration, and market.carts and the version/completed pair 01_catalog.sql owns. Everything is
-- qualified and the search_path is pinned, so a stray public schema on the migration login
-- cannot redirect a write. No grants are declared here: provisioning decides which logins reach
-- these tables.

SET search_path = market, pg_catalog;

-- One row per session an operator confirmed, in place of the settlement no offline provider can
-- report. market.payment_sessions refuses 'authorized' for the offline provider, so a capture that
-- tried to say the same thing twice would have to disagree with the status it is written against;
-- instead the session keeps the status it was opened with and this row is the whole of the claim.
--
-- amount and currency are copied out of the collection by the inserting statement and never
-- supplied by the caller, so a confirmation attests to the promise that was made rather than the
-- one the operator remembered. They are stored rather than joined on read because a capture is
-- evidence: like market.receipts, it has to outlive the row it names, and a value read back from a
-- parent that has since been rewritten is no longer evidence of anything.
--
-- Neither foreign key cascades. Deleting the session, or the collection whose amount was copied,
-- fails while a confirmation stands, which is the intended outcome for a trail an operator wrote:
-- the way to undo a capture is a correcting row, not the removal of the record that it happened.
--
-- The unique pair is what makes a second capture of the same session return the first instead of
-- opening a second claim on the same amount, and it is the access path the admin session read takes,
-- so no separate index is declared. created_at is when the confirmation was recorded, not when money
-- moved; this schema has no way to know the latter.
CREATE TABLE market.payment_captures (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    session_id    text    NOT NULL,
    collection_id text    NOT NULL,
    amount        bigint  NOT NULL CHECK (amount >= 0),
    currency      text    NOT NULL,
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, session_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(session_id) <> ''
        AND btrim(collection_id) <> ''),
    -- The same three lower-case letters 07_payments.sql holds a collection to. A capture inherits its
    -- unit from the collection, so anything else here is a row no quote ever produced.
    CHECK (currency ~ '^[a-z]{3}$'),
    FOREIGN KEY (tenant, session_id) REFERENCES market.payment_sessions(tenant, id),
    FOREIGN KEY (tenant, collection_id) REFERENCES market.payment_collections(tenant, id)
);
