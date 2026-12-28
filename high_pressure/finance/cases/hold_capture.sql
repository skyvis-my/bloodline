-- A capture spends only the posted amount of a hold, and an identical replay must not spend it twice.
DO $$
DECLARE
    deadline CONSTANT timestamptz := now() + interval '1 hour';
BEGIN
    IF hp.reserve('t', 'h1', 'a', 600, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reservation of the 600 hold h1 failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 400::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected available 400 on a and 0 on b behind the live hold';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 0::bigint
          AND (id, balance) IN (('a', 1000), ('b', 0))) IS DISTINCT FROM 2
       OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.audit)
       OR EXISTS (SELECT 1 FROM hp.outbox) THEN
        RAISE EXCEPTION 'Reserving must not move balances or leave posting evidence';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval of the seeded instruction i failed';
    END IF;

    IF hp.capture('t', 'h1', 'i', 'maker', 'cap-1') IS DISTINCT FROM 'captured' THEN
        RAISE EXCEPTION 'Expected the approved instruction to capture against live hold h1';
    END IF;
    -- Only the 400 that moved is spent, so 200 of h1 stays reserved and available on a is
    -- balance 600 less the remaining 200, which is the same 400 it was before the capture.
    IF (SELECT account = 'a' AND amount = 600::bigint AND captured = 400::bigint
              AND released IS FALSE AND expires_at = deadline
        FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expected h1 partially captured at 400 of 600, unreleased and unrescheduled';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 400::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Expected available 400 on a and 400 on b after the partial capture';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 1::bigint
          AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected exactly one MYR 4.00 debit from a to b';
    END IF;
    IF (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = 'i') IS DISTINCT FROM TRUE
       OR (SELECT instruction FROM hp.receipts
           WHERE tenant = 't' AND actor = 'maker' AND request_id = 'cap-1') IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Expected the capture to post i once under the maker key';
    END IF;
    IF (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1
       OR EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Expected complete posting evidence and no discrepancies after the capture';
    END IF;

    IF hp.capture('t', 'h1', 'i', 'maker', 'cap-1') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Identical capture must replay the existing receipt';
    END IF;
    IF (SELECT captured FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400::bigint
       OR (SELECT count(*) FROM hp.holds) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Replayed capture must not consume the hold a second time';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 400::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Replayed capture must not change available funds';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 1::bigint
          AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Replayed capture moved balances or revisions again';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1
       OR EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Replayed capture duplicated money movement or evidence';
    END IF;

    IF hp.capture('t', 'h1', 'i', 'maker', 'cap-2') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A fresh key must not capture the already posted instruction again';
    END IF;
    IF (SELECT captured FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400::bigint
       OR hp.available('t', 'a') IS DISTINCT FROM 400::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint
       OR (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'a')
           IS DISTINCT FROM (600::bigint, 1::bigint) THEN
        RAISE EXCEPTION 'Denied capture must leave the hold, available funds and the ledger untouched';
    END IF;
    IF hp.capture('t','different','i','maker','cap-1') IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'Replay incorrectly accepted a different hold';
    END IF;
END $$;
