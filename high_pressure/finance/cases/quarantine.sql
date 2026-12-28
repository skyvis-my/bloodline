-- Five lease failures, each with its backoff simulated away, quarantine the item and
-- remove it from rotation even though it stays due.
DO $$
DECLARE
    round_no integer;
    lease_token text;
    started timestamptz;
    previous_started timestamptz;
    due_at timestamptz;
    previous_due timestamptz;
    quarantine_at timestamptz;
    fenced bigint;
BEGIN
    INSERT INTO hp.outbox (tenant, instruction) VALUES ('t', 'i');

    FOR round_no IN 1..5 LOOP
        lease_token := 'quarantine-' || round_no;

        IF (SELECT count(*) FROM hp.claim(lease_token, 60)
            WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1::bigint THEN
            RAISE EXCEPTION 'Round %: t/i was not claimable before its fifth failure', round_no;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM hp.outbox
                       WHERE tenant = 't' AND instruction = 'i'
                         AND attempts = round_no AND failures = round_no - 1
                         AND lease_id = lease_token AND lease_until > clock_timestamp()
                         AND quarantined_at IS NULL AND delivered_at IS NULL) THEN
            RAISE EXCEPTION 'Round %: claim did not record a live lease on t/i', round_no;
        END IF;

        started := clock_timestamp();
        IF hp.fail_delivery('t', 'i', lease_token) IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'Round %: failure on the live lease was refused', round_no;
        END IF;
        SELECT available_at INTO due_at FROM hp.outbox
        WHERE tenant = 't' AND instruction = 'i';

        IF round_no < 5 THEN
            IF NOT EXISTS (SELECT 1 FROM hp.outbox
                           WHERE tenant = 't' AND instruction = 'i'
                             AND failures = round_no AND quarantined_at IS NULL
                             AND delivered_at IS NULL AND lease_id IS NULL
                             AND lease_until IS NULL AND available_at > clock_timestamp()) THEN
                RAISE EXCEPTION 'Round %: failure was not counted once with a future retry', round_no;
            END IF;
            IF due_at - started >= interval '1 hour' THEN
                RAISE EXCEPTION 'Round %: retry delay % is not bounded', round_no, due_at - started;
            END IF;
            IF round_no > 1 AND due_at - started <= previous_due - previous_started THEN
                RAISE EXCEPTION 'Round %: retry delay did not grow beyond the previous backoff', round_no;
            END IF;

            -- Simulated time: pass the wait instead of sleeping through it.
            UPDATE hp.outbox SET available_at = clock_timestamp() - interval '1 second'
            WHERE tenant = 't' AND instruction = 'i';
            previous_started := started;
            previous_due := due_at;
        END IF;
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND failures = 5 AND attempts = 5 AND delivered_at IS NULL
                     AND quarantined_at IS NOT NULL AND lease_id IS NULL
                     AND lease_until IS NULL) THEN
        RAISE EXCEPTION 'Expected five counted lease failures and a quarantined t/i';
    END IF;

    -- The fifth failure reschedules the item immediately, so it is due and unleased.
    -- Only the quarantine may keep it out of rotation.
    UPDATE hp.outbox SET available_at = clock_timestamp() - interval '1 hour'
    WHERE tenant = 't' AND instruction = 'i';
    SELECT quarantined_at, generation INTO quarantine_at, fenced FROM hp.outbox
    WHERE tenant = 't' AND instruction = 'i';

    IF EXISTS (SELECT 1 FROM hp.claim('quarantine-idle', 3600)) THEN
        RAISE EXCEPTION 'Quarantined t/i was claimed again';
    END IF;
    IF (SELECT count(*) FROM hp.lease_tokens AS lt
        WHERE lt.token = 'quarantine-idle') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Refused claim on quarantined work consumed a lease token';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND failures = 5 AND attempts = 5 AND delivered_at IS NULL
                     AND quarantined_at IS NOT DISTINCT FROM quarantine_at
                     AND generation IS NOT DISTINCT FROM fenced
                     AND lease_id IS NULL AND lease_until IS NULL) THEN
        RAISE EXCEPTION 'Refused claim changed the quarantined t/i row';
    END IF;

    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker', 'a', 'b', 'MYR', 400);
    INSERT INTO hp.outbox (tenant, instruction) VALUES ('t', 'j');

    IF (SELECT (tenant, instruction) FROM hp.claim('quarantine-ctl', 60))
        IS DISTINCT FROM ('t'::text, 'j'::text) THEN
        RAISE EXCEPTION 'Quarantine must not withhold due control work t/j';
    END IF;
    IF hp.fail_delivery('t', 'j', 'quarantine-ctl') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Control t/j failure on its live lease was refused';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'j'
                     AND attempts = 1 AND failures = 1 AND quarantined_at IS NULL
                     AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'Control t/j must open its own retry budget';
    END IF;
    IF (SELECT count(*) FROM hp.outbox
        WHERE tenant = 't' AND instruction = 'i'
          AND failures = 5 AND quarantined_at IS NOT NULL) IS DISTINCT FROM 1::bigint THEN
        RAISE EXCEPTION 'Quarantine must stay confined to t/i';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.outbox WHERE delivered_at IS NOT NULL)
       OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.instructions WHERE posted)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000::bigint ELSE 0::bigint END) THEN
        RAISE EXCEPTION 'Retry bookkeeping must not deliver work or move funds';
    END IF;
END $$;
