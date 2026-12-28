DO $$
BEGIN
    INSERT INTO accounts (tenant, id, currency) VALUES ('t', 'usd', 'USD');
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'fx', 'maker', 'a', 'usd', 'MYR', 400);

    IF approve('t', 'fx', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Cross-currency test setup failed approval';
    END IF;
    IF post('t', 'fx', 'maker', 'fx-key') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Expected denial for MYR transfer to USD account';
    END IF;

    IF (SELECT (balance, revision) FROM accounts WHERE tenant = 't' AND id = 'a')
           IS DISTINCT FROM (1000::bigint, 0::bigint)
       OR (SELECT (balance, revision) FROM accounts WHERE tenant = 't' AND id = 'usd')
           IS DISTINCT FROM (0::bigint, 0::bigint) THEN
        RAISE EXCEPTION 'Denied transfer changed account state';
    END IF;
    IF (SELECT posted FROM instructions WHERE tenant = 't' AND id = 'fx') IS DISTINCT FROM false
       OR EXISTS (SELECT FROM receipts WHERE tenant = 't' AND instruction = 'fx')
       OR EXISTS (SELECT FROM journal WHERE tenant = 't' AND instruction = 'fx')
       OR EXISTS (SELECT FROM audit WHERE tenant = 't' AND instruction = 'fx' AND event = 'posted')
       OR EXISTS (SELECT FROM outbox WHERE tenant = 't' AND instruction = 'fx') THEN
        RAISE EXCEPTION 'Denied transfer left posting evidence';
    END IF;
END $$;
