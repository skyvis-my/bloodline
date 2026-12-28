-- A maker limit breach aborts the whole posting transaction, so the request key stays unconsumed
-- and the same submission can post once the limit covers the amount.
DO $$
DECLARE
    outcome text;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed before the limit breach';
    END IF;

    INSERT INTO hp.limits (tenant, actor, max_amount) VALUES ('t', 'maker', 250);

    BEGIN
        PERFORM hp.post('t', 'i', 'maker', 'limit-400');
        RAISE EXCEPTION 'A MYR 400 instruction posted under a MYR 250 maker limit';
    EXCEPTION WHEN SQLSTATE '23514' THEN
        NULL;
    END;

    IF EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'a')
           IS DISTINCT FROM (1000::bigint, 0::bigint)
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'b')
           IS DISTINCT FROM (0::bigint, 0::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.instructions
                      WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND posted IS FALSE)
       OR NOT EXISTS (SELECT 1 FROM hp.audit
                      WHERE tenant = 't' AND instruction = 'i' AND actor = 'checker' AND event = 'approved')
       OR (SELECT max_amount FROM hp.limits WHERE tenant = 't' AND actor = 'maker')
           IS DISTINCT FROM 250 THEN
        RAISE EXCEPTION 'Limit breach must keep the approval and roll back every posting effect';
    END IF;

    UPDATE hp.limits SET max_amount = 400 WHERE tenant = 't' AND actor = 'maker';
    outcome := hp.post('t', 'i', 'maker', 'limit-400');
    IF outcome IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Retrying the unconsumed key at exactly the MYR 400 limit must post, got %', outcome;
    END IF;
    IF (SELECT instruction FROM hp.receipts
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'limit-400') IS DISTINCT FROM 'i'
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 600
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 400
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected one MYR 400 debit after the raised limit';
    END IF;

    DELETE FROM hp.limits WHERE tenant = 't' AND actor = 'maker';
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'over', 'maker', 'a', 'b', 'MYR', 450);
    IF hp.approve('t', 'over', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for the limit-free instruction';
    END IF;
    outcome := hp.post('t', 'over', 'maker', 'over-key');
    IF outcome IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'A maker without a limit row must be unrestricted, got %', outcome;
    END IF;

    IF (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 150
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 850
       OR (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 2) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit WHERE event = 'posted') IS DISTINCT FROM 2
       OR EXISTS (SELECT 1 FROM hp.limits)
       OR EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Limit-free posting must move each account twice and reconcile';
    END IF;
END $$;
