DO $$
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected approval before posting';
    END IF;
    IF post('t', 'i', 'maker', 'first') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'First request must post the instruction';
    END IF;
    IF post('t', 'i', 'maker', 'second') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A new request key must not allow a second posting';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 600 AND revision = 1)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 400 AND revision = 1) THEN
        RAISE EXCEPTION 'Each account must reflect exactly one transfer';
    END IF;
    IF (SELECT array_agg(request_id) FROM receipts WHERE tenant = 't' AND actor = 'maker' AND instruction = 'i') IS DISTINCT FROM ARRAY['first'] THEN
        RAISE EXCEPTION 'Only the first request may have a receipt';
    END IF;
    IF (SELECT count(*) FROM journal WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM audit WHERE tenant = 't' AND instruction = 'i' AND event = 'posted') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM outbox WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected two journal legs, one posting event and one outbox item';
    END IF;
END $$;
