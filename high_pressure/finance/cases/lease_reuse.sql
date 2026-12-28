-- A lease token is single-use: once it has claimed work it can never claim again,
-- even after its lease expired, so a slow worker cannot fence out the current owner.
DO $$
BEGIN
    INSERT INTO hp.outbox (tenant, instruction) VALUES ('t', 'i');

    IF (SELECT (tenant, instruction) FROM hp.claim('stale', 60))
        IS DISTINCT FROM ('t'::text, 'i'::text) THEN
        RAISE EXCEPTION 'Expected the first claim to lease t/i with token stale';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND attempts = 1 AND lease_id = 'stale'
                     AND lease_until > clock_timestamp() AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'First claim did not record an active lease for token stale';
    END IF;

    -- Expire the lease without finishing it, as a worker that died mid-delivery would.
    UPDATE hp.outbox SET lease_until = clock_timestamp() - interval '1 second'
     WHERE tenant = 't' AND instruction = 'i' AND lease_id = 'stale';

    IF EXISTS (SELECT 1 FROM hp.claim('stale', 60)) THEN
        RAISE EXCEPTION 'Expired lease on t/i was reclaimed with the same token';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND attempts = 1 AND lease_id = 'stale'
                     AND lease_until < clock_timestamp() AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'Refused reuse changed the expired lease on t/i';
    END IF;
    IF (SELECT count(*) FROM hp.lease_tokens WHERE token = 'stale')
        IS DISTINCT FROM 1::bigint THEN
        RAISE EXCEPTION 'Refused reuse must leave exactly one consumed record for token stale';
    END IF;

    IF hp.finish('t', 'i', 'stale') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'An expired lease finished delivery with token stale';
    END IF;

    IF (SELECT count(*) FROM hp.claim('fresh', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1::bigint THEN
        RAISE EXCEPTION 'Expected reclamation of the expired lease with a new token';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND attempts = 2 AND lease_id = 'fresh'
                     AND lease_until > clock_timestamp() AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'Reclamation did not record a second active lease for token fresh';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.claim('stale', 60)) THEN
        RAISE EXCEPTION 'Superseded token stale claimed t/i again';
    END IF;
    IF hp.finish('t', 'i', 'stale') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Superseded token stale finished delivery after reclamation';
    END IF;

    IF hp.finish('t', 'i', 'fresh') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Current token fresh could not finish delivery on t/i';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i'
                     AND attempts = 2 AND delivered_at IS NOT NULL
                     AND lease_id IS NULL AND lease_until IS NULL) THEN
        RAISE EXCEPTION 'Finished delivery left a lease or changed the attempt count';
    END IF;

    -- Delivered work offers nothing to claim, so it must not consume a token either.
    IF EXISTS (SELECT 1 FROM hp.claim('idle', 60)) THEN
        RAISE EXCEPTION 'Claim returned delivered work t/i';
    END IF;
    IF (SELECT count(*) FROM hp.lease_tokens WHERE token = 'idle')
        IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'A claim with no work consumed lease token idle';
    END IF;
END $$;
