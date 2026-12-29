DO $$
DECLARE
    deadline CONSTANT timestamptz := now() + interval '1 hour';
    outcome text;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval of the seeded instruction failed';
    END IF;

    IF hp.reserve('t', 'h1', 'a', 800, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reserving 800 against a balance of 1000 failed';
    END IF;
    IF (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 1000::bigint
       OR hp.available('t', 'a') IS DISTINCT FROM 200::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected a raw balance of 1000 with only 200 available on a';
    END IF;

    outcome := hp.post('t', 'i', 'maker', 'debit');
    IF outcome IS DISTINCT FROM 'insufficient' THEN
        RAISE EXCEPTION 'A plain post dipping below a live hold returned %', outcome;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM hp.accounts
                   WHERE tenant = 't' AND id = 'a' AND balance = 1000::bigint AND revision = 0::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'b' AND balance = 0::bigint AND revision = 0::bigint) THEN
        RAISE EXCEPTION 'A hold-blocked post (%) must leave both balances and revisions unchanged', outcome;
    END IF;
    IF EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.outbox) THEN
        RAISE EXCEPTION 'A hold-blocked post (%) must write no ledger or delivery evidence', outcome;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.instructions
                   WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND posted IS FALSE)
       OR NOT EXISTS (SELECT 1 FROM hp.audit
                      WHERE tenant = 't' AND instruction = 'i' AND actor = 'checker' AND event = 'approved') THEN
        RAISE EXCEPTION 'A hold-blocked post (%) must leave the instruction approved and unposted', outcome;
    END IF;
    IF (SELECT account = 'a' AND amount = 800::bigint AND captured = 0 AND released IS FALSE
             AND expires_at = deadline
        FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM TRUE
       OR (SELECT count(*) FROM hp.holds WHERE tenant = 't') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'A hold-blocked post (%) must leave the blocking hold live and unconsumed', outcome;
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 200::bigint THEN
        RAISE EXCEPTION 'A hold-blocked post (%) must leave availability at 200', outcome;
    END IF;

    IF hp.release_hold('t', 'h1') IS DISTINCT FROM 'released' THEN
        RAISE EXCEPTION 'Releasing the blocking hold failed';
    END IF;
    IF hp.reserve('t', 'h2', 'a', 400, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reserving 400 against the released hold failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600::bigint THEN
        RAISE EXCEPTION 'Expected 600 available on a once only 400 is held';
    END IF;

    IF hp.post('t', 'i', 'maker', 'debit') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'The held amount must block only the part of the debit that dips below it';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM hp.accounts
                   WHERE tenant = 't' AND id = 'a' AND balance = 600::bigint AND revision = 1::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'b' AND balance = 400::bigint AND revision = 1::bigint) THEN
        RAISE EXCEPTION 'Expected the deferred debit to land 600 on a and 400 on b in one revision each';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 200::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Expected availability a=200 and b=400 after the debit';
    END IF;
    IF (SELECT instruction FROM hp.receipts
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'debit') IS DISTINCT FROM 'i'
       OR (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'The blocked attempt must have left the key free for the posting attempt';
    END IF;
    IF (SELECT captured FROM hp.holds WHERE tenant = 't' AND id = 'h2') IS DISTINCT FROM 0
       OR (SELECT released FROM hp.holds WHERE tenant = 't' AND id = 'h2') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'A plain post must not consume or release an unrelated live hold';
    END IF;
    IF (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'The deferred debit must post exactly one journal pair and one outbox row';
    END IF;
END $$;
