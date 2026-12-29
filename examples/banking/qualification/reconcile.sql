\set ON_ERROR_STOP on

DO $$
DECLARE
    failure text;
BEGIN
    -- Compare the entire ledger in one snapshot. SUM(bigint) returns numeric.
    WITH expected AS (
        SELECT j.tenant, j.currency, leg.account, sum(leg.delta) AS balance
        FROM ledger.journal AS j
        CROSS JOIN LATERAL (
            VALUES (j.debit_account, -j.amount), (j.credit_account, j.amount)
        ) AS leg(account, delta)
        GROUP BY j.tenant, j.currency, leg.account
    )
    SELECT CASE
        WHEN NOT EXISTS (SELECT FROM expected) THEN 'ledger journal is empty'
        WHEN EXISTS (
            SELECT FROM expected AS e
            FULL JOIN ledger.balances AS b USING (tenant, currency, account)
            WHERE e.balance IS DISTINCT FROM b.balance
        ) THEN 'ledger balances diverge from the journal'
    END INTO failure;

    IF failure IS NOT NULL THEN
        RAISE EXCEPTION '%', failure;
    END IF;
END
$$;
