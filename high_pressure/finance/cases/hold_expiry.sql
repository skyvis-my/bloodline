DO $$
DECLARE
    deadline CONSTANT timestamptz := now() + interval '1 hour';
    lapsed CONSTANT timestamptz := clock_timestamp() - interval '1 second';
BEGIN
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected unheld availability a=1000 and b=0';
    END IF;

    IF hp.reserve('t', 'h1', 'a', 400, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reservation of live hold h1 failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Live hold h1 must leave 600 available on a and 0 on b';
    END IF;

    UPDATE hp.holds SET expires_at = lapsed WHERE tenant = 't' AND id = 'h1';
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'Expired hold h1 must stop reducing available funds';
    END IF;
    IF (SELECT count(*) FROM hp.holds) IS DISTINCT FROM 1
       OR (SELECT account = 'a' AND amount = 400::bigint AND captured = 0 AND released IS FALSE
                 AND expires_at <= clock_timestamp()
           FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expiry must keep h1 retained, uncaptured and unreleased with only the deadline past';
    END IF;

    IF hp.reserve('t', 'h2', 'a', 950, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Capacity freed by expiry must be reservable again';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 50::bigint THEN
        RAISE EXCEPTION 'Only live hold h2 may reduce availability, leaving 50';
    END IF;

    UPDATE hp.holds SET expires_at = lapsed WHERE tenant = 't' AND id = 'h2';
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'Every expired hold must stop reducing available funds';
    END IF;

    IF hp.reserve('t', 'h3', 'a', 300, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reservation of live hold h3 failed';
    END IF;
    IF hp.reserve('t', 'h4', 'a', 200, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reservation of live hold h4 failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 500::bigint THEN
        RAISE EXCEPTION 'Both live holds must reduce availability to 500';
    END IF;

    UPDATE hp.holds SET expires_at = lapsed WHERE tenant = 't' AND id = 'h3';
    IF hp.available('t', 'a') IS DISTINCT FROM 800::bigint THEN
        RAISE EXCEPTION 'Expiring h3 must leave live h4 reducing availability to 800';
    END IF;
    IF hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Holds on a must not change availability on b';
    END IF;

    UPDATE hp.holds SET expires_at = lapsed WHERE tenant = 't' AND id = 'h4';
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'Availability must reach 1000 once the last hold expires';
    END IF;
    IF (SELECT count(*) FROM hp.holds WHERE tenant = 't' AND captured = 0 AND released IS FALSE)
           IS DISTINCT FROM 4::bigint THEN
        RAISE EXCEPTION 'Expiry alone must never release or consume a hold row';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'a' AND balance = 1000::bigint AND revision = 0::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'b' AND balance = 0::bigint AND revision = 0::bigint) THEN
        RAISE EXCEPTION 'Holds must move no funds and write no ledger evidence';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval of seeded instruction i failed';
    END IF;
    BEGIN
        IF hp.post('t', 'i', 'maker', 'exp-1') IS DISTINCT FROM 'posted' THEN
            RAISE EXCEPTION 'An expired hold must not block a debit the balance covers';
        END IF;
    EXCEPTION WHEN SQLSTATE '23514' THEN
        RAISE EXCEPTION 'A debit the balance covers must not be blocked once every hold expired: %', SQLERRM
            USING ERRCODE = '23514';
    END;

    IF NOT EXISTS (SELECT 1 FROM hp.accounts
                   WHERE tenant = 't' AND id = 'a' AND balance = 600::bigint AND revision = 1::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'b' AND balance = 400::bigint AND revision = 1::bigint) THEN
        RAISE EXCEPTION 'Expected the unblocked debit to land 600 on a and 400 on b in one revision each';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Expected availability a=600 and b=400 after the debit';
    END IF;
    IF (SELECT count(*) FROM hp.holds WHERE tenant = 't' AND captured = 0 AND released IS FALSE)
           IS DISTINCT FROM 4::bigint THEN
        RAISE EXCEPTION 'A plain post must not consume or release the expired holds';
    END IF;
END $$;
