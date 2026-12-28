DO $$
BEGIN
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker2', 'a', 'b', 'MYR', 250);

    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for i';
    END IF;
    IF approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for j';
    END IF;
    IF post('t', 'i', 'maker', 'shared') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'First maker could not post i';
    END IF;
    IF post('t', 'j', 'maker2', 'shared') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Second maker could not reuse the key for j';
    END IF;

    IF post('t', 'i', 'maker', 'shared') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'First maker could not replay i';
    END IF;
    IF post('t', 'j', 'maker2', 'shared') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Second maker could not replay j';
    END IF;
    IF (SELECT instruction FROM receipts WHERE tenant = 't' AND actor = 'maker' AND request_id = 'shared') IS DISTINCT FROM 'i'
       OR (SELECT instruction FROM receipts WHERE tenant = 't' AND actor = 'maker2' AND request_id = 'shared') IS DISTINCT FROM 'j' THEN
        RAISE EXCEPTION 'Shared key did not preserve separate maker receipts';
    END IF;
    IF (SELECT count(*) FROM accounts WHERE tenant = 't' AND revision = 2
        AND ((id = 'a' AND balance = 350) OR (id = 'b' AND balance = 650))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected both transfers to affect balances exactly once';
    END IF;
END $$;
