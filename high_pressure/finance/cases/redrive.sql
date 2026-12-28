-- A quarantined delivery only re-enters the queue when an active approver records why it may run again.
DO $$
DECLARE
    lease_token text;
    round_no integer;
    quarantined_generation bigint;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval on t/i';
    END IF;
    IF hp.post('t', 'i', 'maker', 'redrive-key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected maker to post t/i';
    END IF;

    -- Approve authority that has been switched off, so a redrive can be refused on membership alone.
    INSERT INTO hp.members (tenant, actor, can_post, can_approve, active, principal)
    VALUES ('t', 'ops', false, true, false, 'ops');

    -- Spend the retry budget so the delivery lands in quarantine.
    FOR round_no IN 1..5 LOOP
        lease_token := 'redrive-budget-' || round_no;
        UPDATE hp.outbox SET available_at = clock_timestamp()
         WHERE tenant = 't' AND instruction = 'i';
        IF NOT EXISTS (SELECT 1 FROM hp.claim(lease_token, 60)
                       WHERE tenant = 't' AND instruction = 'i') THEN
            RAISE EXCEPTION 'Round %: no lease on the pending delivery', round_no;
        END IF;
        IF hp.fail_delivery('t', 'i', lease_token) IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'Round %: failure on the live lease was refused', round_no;
        END IF;
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND failures = 5 AND attempts = 5 AND delivered_at IS NULL
                     AND quarantined_at IS NOT NULL
                     AND lease_id IS NULL AND lease_until IS NULL) THEN
        RAISE EXCEPTION 'Five failed leases did not quarantine t/i: %',
            (SELECT row_to_json(o) FROM hp.outbox AS o
              WHERE tenant = 't' AND instruction = 'i');
    END IF;

    IF EXISTS (SELECT 1 FROM hp.claim('redrive-quarantined', 60)) THEN
        RAISE EXCEPTION 'A quarantined delivery was claimable';
    END IF;
    IF hp.fail_delivery('t', 'i', 'redrive-budget-5') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'A retired quarantine lease recorded another failure';
    END IF;

    IF hp.redrive('t', 'i', 'maker', 'maker may only post') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Posting authority alone was allowed to redrive t/i';
    END IF;
    IF hp.redrive('t', 'i', 'nobody', 'outside the tenant') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'A non-member was allowed to redrive t/i';
    END IF;
    IF hp.redrive('t', 'i', 'ops', 'membership revoked') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'An inactive approver was allowed to redrive t/i';
    END IF;
    IF hp.redrive('t', 'i', 'checker', '   ') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'A blank reason was allowed to redrive t/i';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.redrives) THEN
        RAISE EXCEPTION 'Refused redrive attempts recorded evidence';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND failures = 5 AND attempts = 5 AND quarantined_at IS NOT NULL) THEN
        RAISE EXCEPTION 'A refused redrive attempt changed the quarantine';
    END IF;

    SELECT generation INTO quarantined_generation FROM hp.outbox
     WHERE tenant = 't' AND instruction = 'i';

    IF hp.redrive('t', 'i', 'checker', 'provider timeout cleared') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'An active approver could not redrive the quarantined delivery';
    END IF;

    IF (SELECT count(*) FROM hp.redrives) IS DISTINCT FROM 1
       OR NOT EXISTS (SELECT 1 FROM hp.redrives
                      WHERE tenant = 't' AND instruction = 'i' AND actor = 'checker'
                        AND reason = 'provider timeout cleared' AND at_time > now()) THEN
        RAISE EXCEPTION 'Redrive did not record who, why and when: %',
            (SELECT coalesce(string_agg(actor || '=' || reason, ', '), 'none') FROM hp.redrives);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND failures = 0 AND delivered_at IS NULL AND quarantined_at IS NULL
                     AND lease_id IS NULL AND lease_until IS NULL
                     AND available_at <= clock_timestamp()) THEN
        RAISE EXCEPTION 'Redrive did not return t/i to the queue: %',
            (SELECT row_to_json(o) FROM hp.outbox AS o
              WHERE tenant = 't' AND instruction = 'i');
    END IF;

    IF hp.finish('t', 'i', 'redrive-budget-5') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'A pre-quarantine lease acknowledged the redriven delivery';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.claim('redrive-budget-5', 60)) THEN
        RAISE EXCEPTION 'A consumed lease token claimed the redriven delivery again';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND attempts = 5 AND lease_id IS NULL AND generation = quarantined_generation) THEN
        RAISE EXCEPTION 'Refusing a reused lease token changed the delivery';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM hp.claim('redrive-after', 60)
                   WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'The redriven delivery never became eligible for a fresh lease';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND attempts = 6 AND failures = 0 AND quarantined_at IS NULL
                     AND lease_id = 'redrive-after' AND lease_until > clock_timestamp()
                     AND generation > quarantined_generation) THEN
        RAISE EXCEPTION 'The redriven lease was not fenced and recorded: %',
            (SELECT row_to_json(o) FROM hp.outbox AS o
              WHERE tenant = 't' AND instruction = 'i');
    END IF;

    IF (SELECT string_agg(balance::text, ',' ORDER BY id) FROM hp.accounts WHERE tenant = 't')
        IS DISTINCT FROM '600,400'
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'i')
        IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.receipts WHERE tenant = 't' AND instruction = 'i')
        IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Redrive moved money that had already been posted';
    END IF;

    IF hp.redrive('t', 'i', 'checker', 'already eligible') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Redrive is limited to quarantined deliveries';
    END IF;
    IF (SELECT count(*) FROM hp.redrives) IS DISTINCT FROM 1
       OR NOT EXISTS (SELECT 1 FROM hp.outbox
                      WHERE tenant = 't' AND instruction = 'i'
                        AND failures = 0 AND attempts = 6 AND lease_id = 'redrive-after') THEN
        RAISE EXCEPTION 'A refused redrive rewrote the evidence or the active lease';
    END IF;

    BEGIN
        UPDATE hp.redrives SET reason = 'rewritten after the fact'
        WHERE tenant = 't' AND instruction = 'i';
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Redrive evidence update was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'redrive evidence is immutable' THEN RAISE; END IF;
    END;

    BEGIN
        DELETE FROM hp.redrives WHERE tenant = 't' AND instruction = 'i';
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Redrive evidence delete was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'redrive evidence is immutable' THEN RAISE; END IF;
    END;

    BEGIN
        TRUNCATE hp.redrives;
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Redrive evidence truncate was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'redrive evidence is immutable' THEN RAISE; END IF;
    END;

    IF (SELECT reason FROM hp.redrives
        WHERE tenant = 't' AND instruction = 'i' AND actor = 'checker')
        IS DISTINCT FROM 'provider timeout cleared' THEN
        RAISE EXCEPTION 'Redrive evidence was not preserved';
    END IF;
END $$;
