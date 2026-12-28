DO $$
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed before missing outbox test';
    END IF;
    IF post('t', 'i', 'maker', 'missing-outbox') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Posting failed before missing outbox test';
    END IF;
    IF EXISTS (SELECT 1 FROM discrepancies) THEN
        RAISE EXCEPTION 'Complete posting should have no discrepancies';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    DELETE FROM outbox WHERE tenant = 't' AND instruction = 'i';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Expected an outbox entry for the posted instruction';
    END IF;
    IF (SELECT count(*) FROM discrepancies) IS DISTINCT FROM 1
       OR NOT EXISTS (SELECT 1 FROM discrepancies
                      WHERE tenant = 't' AND instruction = 'i' AND reason = 'outbox') THEN
        RAISE EXCEPTION 'Expected exactly one missing outbox discrepancy for t/i';
    END IF;
END $$;
