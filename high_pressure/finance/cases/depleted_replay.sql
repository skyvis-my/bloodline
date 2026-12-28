DO $$
BEGIN
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'drain', 'maker', 'a', 'b', 'MYR', 1000);

    IF approve('t', 'drain', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected approval for the full balance';
    END IF;
    IF post('t', 'drain', 'maker', 'req-13') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected full-balance transfer to post';
    END IF;
    IF (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Expected depleted source before retry';
    END IF;

    IF post('t', 'drain', 'maker', 'req-13') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Identical retry must replay despite depleted funds';
    END IF;
    IF (SELECT count(*) FROM accounts WHERE tenant = 't' AND revision = 1
        AND (id, balance) IN (('a', 0), ('b', 1000))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Retry must preserve balances and revisions';
    END IF;
    IF (SELECT count(*) FROM receipts) IS DISTINCT FROM 1
       OR (SELECT instruction FROM receipts WHERE tenant = 't' AND actor = 'maker'
           AND request_id = 'req-13') IS DISTINCT FROM 'drain'
       OR (SELECT count(*) FROM journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM audit) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM outbox) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected evidence of exactly one posting after retry';
    END IF;
END $$;
