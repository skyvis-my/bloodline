DO $$
DECLARE
    opening_a bigint;
    opening_b bigint;
BEGIN
    IF EXISTS (SELECT 1 FROM hp.balance_drift) THEN
        RAISE EXCEPTION 'Seeded openings must reconcile before any posting';
    END IF;

    SELECT balance INTO opening_a FROM hp.accounts WHERE tenant = 't' AND id = 'a';
    SELECT balance INTO opening_b FROM hp.accounts WHERE tenant = 't' AND id = 'b';
    IF opening_a IS DISTINCT FROM 1000 OR opening_b IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Expected seeded balances a=1000 and b=0';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for i';
    END IF;
    IF hp.post('t', 'i', 'maker', 'open-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Maker submission could not post i';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.balance_drift) THEN
        RAISE EXCEPTION 'Approved posting reported drift: %',
            (SELECT string_agg(account || ' actual=' || actual || ' expected=' || expected, ', ' ORDER BY account)
             FROM hp.balance_drift WHERE tenant = 't');
    END IF;

    UPDATE hp.accounts SET balance = 599 WHERE tenant = 't' AND id = 'a';
    UPDATE hp.accounts SET balance = 401 WHERE tenant = 't' AND id = 'b';

    IF (SELECT count(*) FROM hp.balance_drift) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected both bypassed accounts to report drift, got %',
            (SELECT count(*) FROM hp.balance_drift);
    END IF;
    IF (SELECT count(*) FROM hp.balance_drift
        WHERE tenant = 't' AND (account, actual, expected) IN (('a', 599, 600), ('b', 401, 400)))
        IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Net-zero balance edits escaped the projected expectations';
    END IF;
    IF (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 1) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected drift detection without any revision movement';
    END IF;
    IF (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Direct balance writes must not touch the journal or receipts';
    END IF;

    UPDATE hp.accounts SET balance = opening_a - 400 WHERE tenant = 't' AND id = 'a';
    UPDATE hp.accounts SET balance = opening_b + 400 WHERE tenant = 't' AND id = 'b';

    IF EXISTS (SELECT 1 FROM hp.balance_drift) THEN
        RAISE EXCEPTION 'Reconciled balances must clear every drift row';
    END IF;
END $$;
