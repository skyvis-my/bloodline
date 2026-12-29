ALTER TABLE audit ADD CONSTRAINT case19_reject_posted CHECK (event <> 'posted');

DO $$
DECLARE
    failed_constraint text;
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed before posting';
    END IF;

    BEGIN
        PERFORM post('t', 'i', 'maker', 'retry');
        RAISE EXCEPTION 'Posting must propagate the audit insert failure';
    EXCEPTION WHEN SQLSTATE '23514' THEN
        GET STACKED DIAGNOSTICS failed_constraint = CONSTRAINT_NAME;
        IF failed_constraint IS DISTINCT FROM 'case19_reject_posted' THEN
            RAISE;
        END IF;
    END;

    IF NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 1000 AND revision = 0)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 0 AND revision = 0) THEN
        RAISE EXCEPTION 'Audit failure must roll back both balances and revisions';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM instructions
                   WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND posted IS FALSE)
       OR NOT EXISTS (SELECT 1 FROM audit
                      WHERE tenant = 't' AND instruction = 'i' AND actor = 'checker' AND event = 'approved')
       OR EXISTS (SELECT 1 FROM audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM receipts)
       OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM outbox) THEN
        RAISE EXCEPTION 'Audit failure must preserve approval and leave no posting evidence';
    END IF;
END $$;
