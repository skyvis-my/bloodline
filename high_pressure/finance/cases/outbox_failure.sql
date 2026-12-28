DO $$
DECLARE
    failed_constraint text;
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'approval failed';
    END IF;

    BEGIN
        ALTER TABLE outbox ADD CONSTRAINT case45_reject_insert CHECK (false);
        PERFORM post('t', 'i', 'maker', 'key45');
        RAISE EXCEPTION 'post did not propagate the outbox failure';
    EXCEPTION WHEN check_violation THEN
        GET STACKED DIAGNOSTICS failed_constraint = CONSTRAINT_NAME;
        IF failed_constraint IS DISTINCT FROM 'case45_reject_insert' THEN
            RAISE;
        END IF;
    END;

    IF NOT EXISTS (SELECT FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 1000 AND revision = 0)
       OR NOT EXISTS (SELECT FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 0 AND revision = 0)
       OR NOT EXISTS (SELECT FROM instructions WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND NOT posted)
       OR NOT EXISTS (SELECT FROM audit WHERE tenant = 't' AND instruction = 'i' AND event = 'approved' AND actor = 'checker')
       OR EXISTS (SELECT FROM audit WHERE event = 'posted')
       OR EXISTS (SELECT FROM receipts)
       OR EXISTS (SELECT FROM journal)
       OR EXISTS (SELECT FROM outbox) THEN
        RAISE EXCEPTION 'outbox failure did not restore the approved, unposted state';
    END IF;

    IF post('t', 'i', 'maker', 'key45') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'same-key retry failed';
    END IF;
    IF NOT EXISTS (SELECT FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 600 AND revision = 1)
       OR NOT EXISTS (SELECT FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 400 AND revision = 1)
       OR NOT EXISTS (SELECT FROM instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR NOT EXISTS (SELECT FROM receipts WHERE tenant = 't' AND actor = 'maker' AND request_id = 'key45' AND instruction = 'i')
       OR NOT EXISTS (SELECT FROM journal WHERE tenant = 't' AND instruction = 'i' AND account = 'a' AND delta = -400)
       OR NOT EXISTS (SELECT FROM journal WHERE tenant = 't' AND instruction = 'i' AND account = 'b' AND delta = 400)
       OR NOT EXISTS (SELECT FROM audit WHERE tenant = 't' AND instruction = 'i' AND event = 'posted' AND actor = 'maker')
       OR NOT EXISTS (SELECT FROM outbox WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'retry did not post the transfer exactly once';
    END IF;
END $$;
