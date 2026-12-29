DO $$
BEGIN
    PERFORM ledger.post('recon', 'sale', 'USD', 'cash', 'sales', 125);
    PERFORM ledger.post('recon', 'adjustment', 'USD', 'reserve', 'sales', 25);

    IF EXISTS (SELECT 1 FROM ledger.reconcile('recon')) THEN
        RAISE EXCEPTION 'Reconciliation must return no rows for a balanced projection';
    END IF;

    UPDATE ledger.balances SET balance = 151
    WHERE tenant = 'recon' AND currency = 'USD' AND account = 'sales';
    DELETE FROM ledger.balances
    WHERE tenant = 'recon' AND currency = 'USD' AND account = 'cash';
    INSERT INTO ledger.balances (tenant, currency, account, balance)
    VALUES ('recon', 'USD', 'extra', 0);

    IF EXISTS (
        WITH wanted(currency, account, expected, actual) AS (
            VALUES ('USD'::text, 'sales'::text, 150::numeric, 151::bigint),
                   ('USD', 'cash', -125, NULL),
                   ('USD', 'extra', NULL, 0)
        ), found AS (
            SELECT currency, account, expected, actual FROM ledger.reconcile('recon')
        )
        (SELECT * FROM wanted EXCEPT ALL SELECT * FROM found)
        UNION ALL
        (SELECT * FROM found EXCEPT ALL SELECT * FROM wanted)
    ) THEN
        RAISE EXCEPTION 'Reconciliation must return exactly the changed, missing and extra USD balances';
    END IF;
END;
$$;
