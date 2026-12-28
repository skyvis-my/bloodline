-- A posted transition that bypasses hp.post must still be refused at the deferred flush when the receipt is the only missing evidence.
DO $$
DECLARE
    checking boolean := false;
    abort_reason text;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed before the receiptless posting attempt';
    END IF;

    BEGIN
        UPDATE hp.instructions SET posted = true WHERE tenant = 't' AND id = 'i';
        INSERT INTO hp.journal (tenant, instruction, account, delta)
        VALUES ('t', 'i', 'a', -400), ('t', 'i', 'b', 400);
        INSERT INTO hp.audit (tenant, instruction, actor, event)
        VALUES ('t', 'i', 'maker', 'posted');
        INSERT INTO hp.outbox (tenant, instruction) VALUES ('t', 'i');
        UPDATE hp.accounts SET balance = balance - 400, revision = revision + 1
         WHERE tenant = 't' AND id = 'a';
        UPDATE hp.accounts SET balance = balance + 400, revision = revision + 1
         WHERE tenant = 't' AND id = 'b';

        IF (SELECT string_agg(reason, ',' ORDER BY reason) FROM hp.discrepancies
            WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 'receipt' THEN
            RAISE EXCEPTION 'Expected a posting that is complete apart from the receipt, got %',
                COALESCE((SELECT string_agg(reason, ',' ORDER BY reason) FROM hp.discrepancies), 'nothing');
        END IF;

        checking := true;
        SET CONSTRAINTS ALL IMMEDIATE;
        RAISE EXCEPTION 'Deferred checks accepted a posted instruction with no receipt';
    EXCEPTION WHEN SQLSTATE '23514' THEN
        IF checking IS DISTINCT FROM true THEN
            RAISE;
        END IF;
        abort_reason := SQLERRM;
    END;

    IF abort_reason IS NULL OR abort_reason NOT LIKE '%receipt%' THEN
        RAISE EXCEPTION 'The receiptless posted transition must fail the flush on the receipt, got %',
            COALESCE(abort_reason, 'no aborted check');
    END IF;

    IF EXISTS (SELECT 1 FROM hp.instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE revision <> 0) THEN
        RAISE EXCEPTION 'The refused posted transition must leave no ledger, receipt or queue evidence';
    END IF;

    SET CONSTRAINTS ALL DEFERRED;
    IF hp.post('t', 'i', 'maker', 'guard-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'The receipted control posting for t/i failed';
    END IF;
    SET CONSTRAINTS ALL IMMEDIATE;

    IF (SELECT count(*) FROM hp.receipts
        WHERE tenant = 't' AND instruction = 'i' AND actor = 'maker'
          AND request_id = 'guard-1') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected exactly one maker receipt for the control posting';
    END IF;
    IF (SELECT string_agg(balance::text, ',' ORDER BY id) FROM hp.accounts WHERE tenant = 't')
        IS DISTINCT FROM '600,400' THEN
        RAISE EXCEPTION 'Expected the control posting to move MYR 4.00 once, got %',
            (SELECT string_agg(balance::text, ',' ORDER BY id) FROM hp.accounts WHERE tenant = 't');
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'The receipted posting must clear every evidence check, got %',
            (SELECT string_agg(instruction || ':' || reason, ', ' ORDER BY instruction, reason)
             FROM hp.discrepancies);
    END IF;
END $$;
