SET search_path = market, pg_catalog;

-- A removal destroys the customer row, so the filing in market.customer_removals is the only
-- record that the account ever existed. market.addresses has no foreign key back to customers:
-- the deletion sweeps the saved addresses with it, and the count of what was buried has to be
-- filed alongside the email and the group list that survive, or the audit trail quietly understates
-- how much personal data one request destroyed.
--
-- The default keeps every filing written before the sweep from reading as an uncounted zero: the
-- column is the number of addresses removed by that request, and an older row removed none.
ALTER TABLE market.customer_removals
    ADD COLUMN addresses bigint NOT NULL DEFAULT 0;

ALTER TABLE market.customer_removals
    ADD CONSTRAINT customer_removals_addresses_bound CHECK (addresses >= 0);
