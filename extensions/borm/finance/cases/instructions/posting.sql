DO $$
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval';
    END IF;
    IF post('t', 'i', 'maker', 'req-11') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected maker submission to post';
    END IF;

    IF (SELECT count(*) FROM accounts
        WHERE tenant = 't' AND currency = 'MYR' AND revision = 1
          AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected balances a=600 and b=400, both at revision 1';
    END IF;
    IF (SELECT approved_by = 'checker' AND posted FROM instructions
        WHERE tenant = 't' AND id = 'i') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expected posted instruction with checker approval';
    END IF;
    IF (SELECT count(*) FROM receipts) IS DISTINCT FROM 1
       OR (SELECT instruction FROM receipts
           WHERE tenant = 't' AND actor = 'maker' AND request_id = 'req-11') IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Expected exactly one maker receipt for i';
    END IF;
    IF (SELECT count(*) FROM journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM journal WHERE tenant = 't' AND instruction = 'i'
           AND (account, delta) IN (('a', -400), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected journal debit a=-400 and credit b=400';
    END IF;
    IF (SELECT count(*) FROM audit) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM audit WHERE tenant = 't' AND instruction = 'i'
           AND (actor, event) IN (('checker', 'approved'), ('maker', 'posted'))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected checker approval and maker posting audit events';
    END IF;
    IF (SELECT count(*) FROM outbox) IS DISTINCT FROM 1
       OR (SELECT attempts = 0 AND delivered_at IS NULL AND lease_id IS NULL AND lease_until IS NULL
           FROM outbox WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expected one pending, unclaimed outbox item for i';
    END IF;
    IF EXISTS (SELECT 1 FROM discrepancies) THEN
        RAISE EXCEPTION 'Expected no posting discrepancies';
    END IF;
END $$;
