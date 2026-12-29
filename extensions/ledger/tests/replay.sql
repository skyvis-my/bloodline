DO $$
DECLARE
    journal_id bigint;
    payload record;
BEGIN
    journal_id := ledger.post('replay', 'transfer', 'USD', 'cash', 'sales', 125);
    IF journal_id IS NULL OR
       ledger.post('replay', 'transfer', 'USD', 'cash', 'sales', 125) IS DISTINCT FROM journal_id THEN
        RAISE EXCEPTION 'Exact retry must return the original journal ID';
    END IF;

    FOR payload IN
        SELECT * FROM (VALUES
            ('currency',       'EUR', 'cash',    'sales',   125),
            ('debit_account',  'USD', 'reserve', 'sales',   125),
            ('credit_account', 'USD', 'cash',    'revenue', 125),
            ('amount',         'USD', 'cash',    'sales',   126)
        ) AS changes(field, currency, debit_account, credit_account, amount)
    LOOP
        BEGIN
            PERFORM ledger.post('replay', 'transfer', payload.currency,
                                payload.debit_account, payload.credit_account, payload.amount::bigint);
            RAISE EXCEPTION 'Changing % must raise SQLSTATE 23505', payload.field;
        EXCEPTION WHEN unique_violation THEN
            NULL;
        END;
    END LOOP;

    IF ledger.balance('replay', 'USD', 'cash') IS DISTINCT FROM -125 OR
       ledger.balance('replay', 'USD', 'sales') IS DISTINCT FROM 125 THEN
        RAISE EXCEPTION 'Replay must leave cash at -125 and sales at 125';
    END IF;
END;
$$;
