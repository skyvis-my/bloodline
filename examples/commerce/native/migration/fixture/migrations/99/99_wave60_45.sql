SET search_path = market, pg_catalog;

-- Admin Medusa records who ordered a capture, and the console reads that author back off the
-- capture it lists under a payment. The storefront records nothing, so the column stays NULL for
-- every money movement the checkout made on its own and only an administered capture is attributed.
ALTER TABLE market.payment_captures
    ADD COLUMN created_by text;

ALTER TABLE market.payment_captures
    ADD CONSTRAINT payment_captures_created_by_shape CHECK (created_by IS NULL
        OR created_by COLLATE "C" ~ '^[A-Za-z0-9_-]{1,64}$');

-- A payment session names the refunds it gave back, and an operator comparing what was captured
-- against what came back reads both off the session. Without this index every session detail scans
-- the whole refund ledger, and the list page pays for that scan once per session on the page.
CREATE INDEX IF NOT EXISTS refunds_session_idx ON market.refunds (tenant, session_id);
