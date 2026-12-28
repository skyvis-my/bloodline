DO $$
DECLARE
    target text;
    first_expiry timestamptz;
BEGIN
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected unheld availability a=1000 and b=0';
    END IF;

    IF hp.reserve('t', 'h1', 'a', 400, now() + interval '1 hour')
        IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Initial reservation of h1 failed';
    END IF;
    IF (SELECT captured = 0 AND released IS FALSE AND account = 'a' AND amount = 400::bigint
        FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expected live, uncaptured h1 hold on account a';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600::bigint THEN
        RAISE EXCEPTION 'Live hold must reduce available funds to 600';
    END IF;

    IF hp.release_hold('t', 'h1') IS DISTINCT FROM 'released' THEN
        RAISE EXCEPTION 'Release of live hold h1 failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'Released hold must restore available funds to 1000';
    END IF;
    IF (SELECT captured = 0 AND released IS TRUE AND amount = 400::bigint
             AND expires_at <= clock_timestamp()
        FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expected h1 retained with its amount, released, uncaptured and expired';
    END IF;
    SELECT expires_at INTO first_expiry FROM hp.holds WHERE tenant = 't' AND id = 'h1';

    IF hp.release_hold('t', 'h1') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Repeat release of h1 was not replayed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'Replayed release must not alter available funds';
    END IF;
    IF (SELECT expires_at IS NOT DISTINCT FROM first_expiry
        FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Replayed release must leave the released hold untouched';
    END IF;
    IF (SELECT count(*) FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Replayed release must not add or remove hold rows';
    END IF;

    FOREACH target IN ARRAY ARRAY['missing', '', NULL]::text[] LOOP
        IF hp.release_hold('t', target) IS DISTINCT FROM 'denied' THEN
            RAISE EXCEPTION 'Release of hold % must be denied', COALESCE(target, '<null>');
        END IF;
    END LOOP;
    IF hp.release_hold('u', 'h1') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Release must be denied for another tenant';
    END IF;
    IF (SELECT count(*) FROM hp.holds WHERE tenant = 't') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Denied releases must not create holds';
    END IF;

    IF hp.reserve('t', 'h2', 'a', 700, now() + interval '1 hour')
        IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reservation of h2 failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 300::bigint THEN
        RAISE EXCEPTION 'Live hold h2 must leave only 300 available';
    END IF;
    IF hp.release_hold('t', 'h2') IS DISTINCT FROM 'released' THEN
        RAISE EXCEPTION 'Release of live hold h2 failed';
    END IF;
    IF hp.release_hold('t', 'h2') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Repeat release of h2 was not replayed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'Both released holds must stop reducing available funds';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'a' AND balance = 1000::bigint AND revision = 0::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                      WHERE tenant = 't' AND id = 'b' AND balance = 0::bigint AND revision = 0::bigint) THEN
        RAISE EXCEPTION 'Hold lifecycle must move no funds and write no ledger evidence';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval of seeded instruction i failed';
    END IF;
    IF hp.post('t', 'i', 'maker', 'rel-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Approved instruction must post once every hold is released';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Expected post-hold availability a=600 and b=400';
    END IF;
END $$;
