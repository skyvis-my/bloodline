DO $$
BEGIN
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker', 'a', 'b', 'MYR', 400);

    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'First instruction approval failed';
    END IF;
    IF approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Second instruction approval failed';
    END IF;
    IF post('t', 'i', 'maker', 'key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'First instruction must post';
    END IF;
    IF post('t', 'j', 'maker', 'key') IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'Reusing the key for another approved instruction must conflict';
    END IF;

    IF (SELECT instruction FROM receipts
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'key') IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Conflict must preserve the original receipt';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM instructions
                   WHERE tenant = 't' AND id = 'j' AND approved_by = 'checker' AND posted IS FALSE)
       OR EXISTS (SELECT 1 FROM receipts WHERE tenant = 't' AND instruction = 'j')
       OR EXISTS (SELECT 1 FROM journal WHERE tenant = 't' AND instruction = 'j')
       OR EXISTS (SELECT 1 FROM audit WHERE tenant = 't' AND instruction = 'j' AND event = 'posted')
       OR EXISTS (SELECT 1 FROM outbox WHERE tenant = 't' AND instruction = 'j') THEN
        RAISE EXCEPTION 'Conflict must leave the second instruction approved but unposted';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 600 AND revision = 1)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 400 AND revision = 1) THEN
        RAISE EXCEPTION 'Only the first transfer may change balances and revisions';
    END IF;
END $$;
