-- Every accepted delivery failure counts once and pushes the retry out; a token
-- that no longer owns the lease cannot change delivery state.
DO $$
DECLARE
    first_due timestamptz;
    second_due timestamptz;
    first_start timestamptz;
    second_start timestamptz;
BEGIN
    INSERT INTO hp.outbox (tenant, instruction) VALUES ('t', 'i');

    IF hp.fail_delivery('t', 'i', 'never-claimed') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Delivery failure accepted without an active lease';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i'
                   AND failures = 0 AND quarantined_at IS NULL AND delivered_at IS NULL
                   AND available_at <= clock_timestamp()) THEN
        RAISE EXCEPTION 'Refused failure changed the undelivered outbox row';
    END IF;

    IF (SELECT count(*) FROM hp.claim('lease-a', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Due outbox row was not claimable';
    END IF;

    UPDATE hp.outbox SET lease_until = clock_timestamp() - interval '1 second'
    WHERE tenant = 't' AND instruction = 'i' AND lease_id = 'lease-a';

    IF (SELECT count(*) FROM hp.claim('lease-b', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expired lease was not reclaimable';
    END IF;

    IF hp.fail_delivery('t', 'i', 'lease-a') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Superseded lease token was accepted';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i'
                   AND failures = 0 AND lease_id = 'lease-b' AND quarantined_at IS NULL
                   AND delivered_at IS NULL AND available_at <= clock_timestamp()) THEN
        RAISE EXCEPTION 'Superseded lease token changed delivery state';
    END IF;

    first_start := clock_timestamp();
    IF hp.fail_delivery('t', 'i', 'lease-b') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Failure on the active lease was refused';
    END IF;
    first_due := (SELECT available_at FROM hp.outbox
                  WHERE tenant = 't' AND instruction = 'i');
    IF NOT EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i'
                   AND failures = 1 AND quarantined_at IS NULL AND delivered_at IS NULL
                   AND available_at > clock_timestamp()) THEN
        RAISE EXCEPTION 'First delivery failure was not counted with a future retry time';
    END IF;

    IF hp.fail_delivery('t', 'i', 'lease-b') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Retired lease token counted a second failure';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i'
                   AND failures = 1 AND quarantined_at IS NULL AND delivered_at IS NULL
                   AND available_at IS NOT DISTINCT FROM first_due) THEN
        RAISE EXCEPTION 'Repeated failure on one lease changed the retry state';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.claim('lease-c', 60)
               WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'Delivery became due before its retry delay elapsed';
    END IF;

    UPDATE hp.outbox SET available_at = clock_timestamp()
    WHERE tenant = 't' AND instruction = 'i';

    IF (SELECT count(*) FROM hp.claim('lease-d', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Delivery was not claimable once due';
    END IF;

    second_start := clock_timestamp();
    IF hp.fail_delivery('t', 'i', 'lease-d') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Failure on the reclaimed lease was refused';
    END IF;
    second_due := (SELECT available_at FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i');
    IF NOT EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i'
                   AND failures = 2 AND quarantined_at IS NULL AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'Second delivery failure was not counted exactly once';
    END IF;

    IF second_due - second_start <= first_due - first_start THEN
        RAISE EXCEPTION 'Retry delay did not grow between the first and second failure';
    END IF;
    IF second_due > clock_timestamp() + interval '1 day' THEN
        RAISE EXCEPTION 'Retry delay exceeded the bounded backoff';
    END IF;
END $$;
