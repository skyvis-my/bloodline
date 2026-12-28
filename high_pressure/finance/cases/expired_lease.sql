DO $$
BEGIN
    INSERT INTO outbox (tenant, instruction) VALUES ('t', 'i');

    IF (SELECT count(*) FROM claim('old', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected initial lease on t/i';
    END IF;

    UPDATE outbox SET lease_until = clock_timestamp() - interval '1 second'
    WHERE tenant = 't' AND instruction = 'i' AND lease_id = 'old';

    IF finish('t', 'i', 'old') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Expired lease finished before reclamation';
    END IF;

    IF (SELECT count(*) FROM claim('new', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected reclamation of expired lease on t/i';
    END IF;

    IF finish('t', 'i', 'old') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Stale lease finished after reclamation';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM outbox WHERE tenant = 't' AND instruction = 'i'
                   AND attempts = 2 AND lease_id = 'new' AND lease_until > clock_timestamp()
                   AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'Expected active second lease and no delivery';
    END IF;

    IF finish('t', 'i', 'new') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Reclaimed lease could not finish';
    END IF;
END $$;
