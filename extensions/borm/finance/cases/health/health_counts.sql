DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM hp.delivery_health AS h
        WHERE h.tenant = 't'
          AND (h.pending, h.leased, h.quarantined, h.delivered)
              IS DISTINCT FROM (0::bigint, 0::bigint, 0::bigint, 0::bigint)
    ) THEN
        RAISE EXCEPTION 'Delivery health reported work before any posting';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for t/i';
    END IF;
    IF hp.post('t', 'i', 'maker', 'health43i') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Posting failed for t/i';
    END IF;

    UPDATE hp.outbox SET available_at = clock_timestamp() - interval '5 minutes'
    WHERE tenant = 't' AND instruction = 'i';

    IF (SELECT (h.pending, h.leased, h.quarantined, h.delivered) FROM hp.delivery_health AS h
        WHERE h.tenant = 't') IS DISTINCT FROM (1::bigint, 0::bigint, 0::bigint, 0::bigint) THEN
        RAISE EXCEPTION 'Posted instruction was not counted as one pending delivery';
    END IF;
    IF (SELECT h.oldest_pending FROM hp.delivery_health AS h WHERE h.tenant = 't')
        IS DISTINCT FROM
       (SELECT o.available_at FROM hp.outbox AS o WHERE o.tenant = 't' AND o.instruction = 'i') THEN
        RAISE EXCEPTION 'Pending backlog did not report the oldest available time';
    END IF;

    IF (SELECT c.instruction FROM hp.claim('health43a', 60) AS c) IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Expected the first lease to cover t/i';
    END IF;
    IF (SELECT (h.pending, h.leased, h.quarantined, h.delivered) FROM hp.delivery_health AS h
        WHERE h.tenant = 't') IS DISTINCT FROM (0::bigint, 1::bigint, 0::bigint, 0::bigint) THEN
        RAISE EXCEPTION 'Active lease was not counted as leased instead of pending';
    END IF;
    IF (SELECT h.oldest_pending FROM hp.delivery_health AS h WHERE h.tenant = 't') IS NOT NULL THEN
        RAISE EXCEPTION 'Oldest pending time survived the only pending item';
    END IF;

    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker2', 'a', 'b', 'MYR', 400);
    IF hp.approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for t/j';
    END IF;
    IF hp.post('t', 'j', 'maker2', 'health43j') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Posting failed for t/j';
    END IF;
    UPDATE hp.outbox SET available_at = clock_timestamp() - interval '1 minute'
    WHERE tenant = 't' AND instruction = 'j';

    IF (SELECT (h.pending, h.leased, h.quarantined, h.delivered) FROM hp.delivery_health AS h
        WHERE h.tenant = 't') IS DISTINCT FROM (1::bigint, 1::bigint, 0::bigint, 0::bigint) THEN
        RAISE EXCEPTION 'Leased and newly pending items were not counted separately';
    END IF;
    IF (SELECT h.oldest_pending FROM hp.delivery_health AS h WHERE h.tenant = 't')
        IS DISTINCT FROM
       (SELECT o.available_at FROM hp.outbox AS o WHERE o.tenant = 't' AND o.instruction = 'j') THEN
        RAISE EXCEPTION 'Oldest pending time did not skip the leased item';
    END IF;

    IF hp.finish('t', 'i', 'health43a') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Lease health43a could not finish t/i';
    END IF;
    IF (SELECT (h.pending, h.leased, h.quarantined, h.delivered) FROM hp.delivery_health AS h
        WHERE h.tenant = 't') IS DISTINCT FROM (1::bigint, 0::bigint, 0::bigint, 1::bigint) THEN
        RAISE EXCEPTION 'Finished delivery was not counted as delivered';
    END IF;

    IF (SELECT c.instruction FROM hp.claim('health43b', 60) AS c) IS DISTINCT FROM 'j' THEN
        RAISE EXCEPTION 'Expected the second lease to cover t/j';
    END IF;
    IF (SELECT (h.pending, h.leased, h.quarantined, h.delivered) FROM hp.delivery_health AS h
        WHERE h.tenant = 't') IS DISTINCT FROM (0::bigint, 1::bigint, 0::bigint, 1::bigint) THEN
        RAISE EXCEPTION 'Second lease moved the wrong delivery out of pending';
    END IF;

    IF hp.finish('t', 'j', 'health43b') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Lease health43b could not finish t/j';
    END IF;
    IF (SELECT (h.pending, h.leased, h.quarantined, h.delivered) FROM hp.delivery_health AS h
        WHERE h.tenant = 't') IS DISTINCT FROM (0::bigint, 0::bigint, 0::bigint, 2::bigint) THEN
        RAISE EXCEPTION 'Drained backlog was not counted as two delivered items';
    END IF;
    IF (SELECT h.oldest_pending FROM hp.delivery_health AS h WHERE h.tenant = 't') IS NOT NULL THEN
        RAISE EXCEPTION 'Oldest pending time survived a drained backlog';
    END IF;
    IF (SELECT count(*) FROM hp.outbox AS o WHERE o.tenant = 't' AND o.delivered_at IS NOT NULL)
        IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Delivered health did not match the acknowledged outbox rows';
    END IF;
END $$;
