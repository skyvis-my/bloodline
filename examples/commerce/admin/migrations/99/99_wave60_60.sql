SET search_path = market, pg_catalog;

-- What the subscribers of an event received. The delivery ledger keeps the outcome of an attempt;
-- the values themselves are kept apart so that no list row can carry a live token, and only the
-- payload route, which records who asked, reads them back.
CREATE TABLE IF NOT EXISTS market.event_payloads (
    tenant   text   NOT NULL,
    seq      bigint NOT NULL,
    data     jsonb  NOT NULL,
    metadata jsonb,
    PRIMARY KEY (tenant, seq),
    FOREIGN KEY (tenant, seq) REFERENCES market.outbox (tenant, seq) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND octet_length(tenant) <= 96),
    CHECK (jsonb_typeof(data) = 'object'),
    CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object')
);

-- How many attempts an emit allowed. A retry re-queues an event under the ceiling it was emitted
-- with, so the admin answers with the number the caller chose rather than the bus's default.
ALTER TABLE market.event_deliveries ADD COLUMN IF NOT EXISTS max_attempts bigint
    CHECK (max_attempts IS NULL OR max_attempts > 0);

-- When a kept delivery is deleted. Delivered events stay readable for a retention window and are
-- purged after it, so the row that lists one says how long it will be there.
ALTER TABLE market.event_deliveries ADD COLUMN IF NOT EXISTS expires_at timestamptz;

-- Timestamps leave as UTC wall time, so a page reads the same whatever the session zone is.
CREATE FUNCTION market.event_text(at timestamptz) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN at IS NULL THEN NULL
        ELSE to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END
$$;

-- Whether the event bus generated a subscriber's id: the event it was registered for and a ULID.
-- A generated id means nothing across processes, so a failure that names one cannot be told apart
-- from a subscriber that was dropped, and a retry has to assume it still runs.
CREATE FUNCTION market.event_generated(name text, id text) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
    SELECT id IS NOT NULL AND name IS NOT NULL AND (
        (length(id) > length(name) + 1 AND left(id, length(name) + 1) = name || '-'
            AND right(id, length(id) - length(name) - 1) COLLATE "C" ~ '^[0-9A-HJKMNP-TV-Z]{26}$')
        OR (length(id) = 28 AND left(id, 2) = '*-'
            AND right(id, 26) COLLATE "C" ~ '^[0-9A-HJKMNP-TV-Z]{26}$'))
$$;

-- Failed subscribers of an event that no longer belong to the registry for its name. A retry
-- cannot run them, so they are either dropped from the event or the reason it stays failed.
CREATE FUNCTION market.event_admin_vanished(t text, s bigint, name text) RETURNS text[]
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(array_agg(why.subscriber_id ORDER BY why.subscriber_id), '{}'::text[])
    FROM market.event_admin_failures(t, s) why
    WHERE NOT EXISTS (SELECT 1 FROM market.event_subscribers stay
        WHERE stay.id = why.subscriber_id
          AND jsonb_exists_any(stay.events, ARRAY[name, '*']))
$$;

-- Registered subscribers of an event that never reported back. A retry runs these, so an event
-- without one would be recorded as delivered while nothing handled it again.
CREATE FUNCTION market.event_admin_left(name text, done jsonb) RETURNS text[]
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(array_agg(stay.id ORDER BY stay.id), '{}'::text[])
    FROM market.event_subscribers stay
    WHERE jsonb_exists_any(stay.events, ARRAY[name, '*'])
      AND NOT jsonb_exists(COALESCE(done, '[]'::jsonb), stay.id)
$$;

-- One selected event as a retry sees it: the subscribers free to run, the ones this deployment
-- cannot run on its own, the failures no registry explains, and what the ledger holds today.
CREATE FUNCTION market.event_choice(t text, picked bigint, titled text)
RETURNS TABLE (done jsonb, keeps text[], runs text[], vanish text[], waiting bigint,
               retryable boolean, unverified boolean, outcome text, first_at timestamptz,
               delivered_at timestamptz, failed_at timestamptz, ceiling bigint)
LANGUAGE sql STABLE AS $$
    WITH base AS (
        SELECT COALESCE(d.completed, '[]'::jsonb) AS done,
            COALESCE(d.first_attempt, o.created_at) AS first_at,
            d.delivered_at, d.failed_at, d.max_attempts
        FROM (SELECT 1) probe
        LEFT JOIN market.event_deliveries d ON d.tenant = t AND d.seq = picked
        LEFT JOIN market.outbox o ON o.tenant = t AND o.seq = picked
    ), untried AS (
        SELECT work.id, work.in_process
        FROM market.event_subscribers work, base
        WHERE jsonb_exists_any(work.events, ARRAY[titled, '*'])
          AND NOT jsonb_exists(base.done, work.id)
    ), stays AS (
        SELECT COALESCE(array_agg(id ORDER BY id), '{}'::text[]) AS keeps,
            COALESCE(array_agg(id ORDER BY id) FILTER (WHERE in_process), '{}'::text[]) AS runs,
            COALESCE(count(*) FILTER (WHERE NOT in_process), 0) AS waiting
        FROM untried
    ), gone AS (
        SELECT COALESCE((SELECT array_agg(why.subscriber_id ORDER BY why.subscriber_id)
                FROM market.event_admin_failures(t, picked) why
                WHERE NOT EXISTS (SELECT 1 FROM market.event_subscribers stay
                    WHERE stay.id = why.subscriber_id
                      AND jsonb_exists_any(stay.events, ARRAY[titled, '*']))), '{}'::text[]) AS vanish
    )
    SELECT base.done, stays.keeps, stays.runs, gone.vanish, stays.waiting,
        cardinality(stays.keeps) > 0 OR COALESCE((SELECT true FROM unnest(gone.vanish) hid (v)
            WHERE market.event_generated(titled, hid.v)), false) AS retryable,
        COALESCE((SELECT true FROM unnest(gone.vanish) hid (v)
            WHERE market.event_generated(titled, hid.v)), false) AS unverified,
        CASE WHEN stays.waiting = 0 THEN 'delivered' ELSE 'failed' END AS outcome,
        base.first_at, base.delivered_at, base.failed_at, base.max_attempts
    FROM base, stays, gone
$$;

-- One stored event, as the admin lists it. Both states answer with the same names, so a page can
-- be read by one reader: what a retry would do with an event only answers for a failed one, and a
-- delivered one has no attempt left to make. Neither carries the payload its subscribers got: the
-- detail route adds the masked one and the payload route the values themselves.
CREATE FUNCTION market.event_admin_row(d market.event_deliveries, o market.outbox) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
                'id', d.seq::text,
                'name', o.kind,
                'attempts', CASE WHEN d.state = 'delivered' THEN NULL ELSE d.attempts END,
                'failed_attempts', CASE WHEN d.state = 'delivered' THEN GREATEST(d.attempts - 1, 0)
                    ELSE NULL END,
                'max_attempts', d.max_attempts,
                'ordering_key', o.order_id,
                'completed_subscriber_ids', d.completed,
                'errors', market.event_admin_errors(d.tenant, d.seq),
                'last_error', CASE WHEN d.state = 'delivered' THEN NULL ELSE (
                        SELECT nullif(string_agg(why.message, '; ' ORDER BY why.subscriber_id), '')
                        FROM market.event_admin_failures(d.tenant, d.seq) why) END,
                'missing_subscriber_ids', COALESCE((SELECT jsonb_agg(one ORDER BY one)
                    FROM unnest(gone.vanish) one (v)), '[]'::jsonb),
                'can_retry', CASE WHEN d.state = 'delivered' THEN false
                    ELSE cardinality(market.event_admin_left(o.kind, d.completed)) > 0
                        OR COALESCE((SELECT true FROM unnest(gone.vanish) hid (v)
                            WHERE market.event_generated(o.kind, hid.v)), false) END,
                'created_at', market.event_text(o.created_at),
                'first_attempt', market.event_text(d.first_attempt),
                'last_attempt', market.event_text(d.last_attempt),
                'delivered_at', market.event_text(d.delivered_at),
                'failed_at', market.event_text(d.failed_at),
                'expires_at', market.event_text(d.expires_at))
    FROM (SELECT market.event_admin_vanished(d.tenant, d.seq, o.kind) AS vanish) gone
$$;

-- What became of each subscriber of a stored event: those that failed, those that succeeded, and
-- those registered that did neither. An attempt that recorded failures ran every subscriber
-- registered then, so any other was added since. A subscriber that failed and succeeded since is
-- listed as succeeded, carrying the failure it recovered from. Only subscribers a worker runs are
-- counted: an in-process one ran before the event was ever stored.
CREATE FUNCTION market.event_admin_roster(d market.event_deliveries, o market.outbox)
RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH errors AS (
        SELECT row_number() OVER (ORDER BY why.subscriber_id) AS ord, why.subscriber_id AS id,
            jsonb_build_object('message', why.message, 'stack', why.stack) AS error
        FROM market.event_admin_failures(d.tenant, d.seq) why
    ), landed AS (
        SELECT row_number() OVER (ORDER BY done.at) AS ord, done.value AS id,
            CASE WHEN market.event_generated(o.kind, done.value) THEN NULL ELSE done.value END AS shown
        FROM jsonb_array_elements_text(d.completed) WITH ORDINALITY done(value, at)
    ), queued AS (
        SELECT sub.id, sub.source, row_number() OVER (ORDER BY sub.id) AS ord
        FROM market.event_subscribers sub
        WHERE jsonb_exists_any(sub.events, ARRAY[o.kind, '*']) AND NOT sub.in_process
    ), took AS (
        SELECT e.ord, e.id, e.error FROM errors e
        WHERE d.state <> 'delivered' OR NOT EXISTS (SELECT 1 FROM landed n WHERE n.id = e.id)
    ), failed AS (
        SELECT 0 AS band, hold.ord, jsonb_build_object('id', hold.id, 'status', 'failed',
            'registered', (q.id IS NOT NULL), 'source', q.source, 'error', hold.error) AS run
        FROM took hold LEFT JOIN queued q ON q.id = hold.id
    ), passed AS (
        SELECT CASE WHEN d.state = 'delivered' THEN 1 ELSE 2 END AS band, n.ord,
            jsonb_build_object('id', n.shown, 'status', 'succeeded',
                'registered', (q.id IS NOT NULL), 'source', q.source, 'error', gap.error) AS run
        FROM landed n
        LEFT JOIN queued q ON q.id = n.id
        LEFT JOIN LATERAL (SELECT hit.error FROM errors hit WHERE hit.id = n.id LIMIT 1) gap
            ON d.state = 'delivered'
    ), rest AS (
        SELECT CASE WHEN d.state = 'delivered' THEN 2 ELSE 1 END AS band, q.ord,
            jsonb_build_object('id', q.id,
                'status', CASE WHEN d.state = 'delivered' OR EXISTS (SELECT 1 FROM errors)
                    THEN 'not_run' ELSE 'unfinished' END,
                'registered', true, 'source', q.source, 'error', NULL) AS run
        FROM queued q
        WHERE NOT EXISTS (SELECT 1 FROM took e WHERE e.id = q.id)
          AND NOT EXISTS (SELECT 1 FROM landed n WHERE n.shown = q.id)
    )
    SELECT COALESCE((SELECT jsonb_agg(list.run ORDER BY list.band, list.ord) FROM (
            SELECT band, ord, run FROM failed
            UNION ALL SELECT band, ord, run FROM passed
            UNION ALL SELECT band, ord, run FROM rest) list), '[]'::jsonb)
$$;

-- Failed or delivered events, newest first, one page of them. The whole state is counted, so a
-- page says how much of the ledger sits behind it.
CREATE FUNCTION market.event_admin_page(t text, wanted text, widest bigint) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'events', COALESCE((SELECT jsonb_agg(front.item ORDER BY front.then DESC, front.seq DESC)
            FROM (SELECT d.seq,
                    CASE WHEN d.state = 'delivered' THEN d.delivered_at ELSE d.failed_at END AS then,
                    market.event_admin_row(d, o) AS item
                  FROM market.event_deliveries d
                  JOIN market.outbox o ON o.tenant = d.tenant AND o.seq = d.seq
                  WHERE d.tenant = t AND d.state = wanted
                  ORDER BY 2 DESC NULLS LAST, d.seq DESC
                  LIMIT widest) front), '[]'::jsonb),
        'count', (SELECT count(*) FROM market.event_deliveries seen
            WHERE seen.tenant = t AND seen.state = wanted),
        'offset', 0,
        'limit', widest)
$$;

-- One stored event with what became of each of its subscribers and its values hidden. The object
-- answers both flat, as this application's runner reads a detail body, and under `event`, as the
-- Admin API wraps it. `metadata` belongs to the payload route, never to a detail body.
CREATE FUNCTION market.event_admin_detail(t text, id text, wanted text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH kept AS (
        SELECT o.seq IS NOT NULL AND d.seq IS NOT NULL AS known,
            jsonb_set(market.event_admin_row(d, o), '{subscribers}',
                market.event_admin_roster(d, o))
            || jsonb_build_object('data', market.event_mask(COALESCE(p.data,
                jsonb_build_object('ordering_key', o.order_id)))) AS body
        FROM (SELECT 1) probe
        LEFT JOIN market.outbox o ON o.tenant = t AND o.seq::text = id
        LEFT JOIN market.event_deliveries d ON d.tenant = o.tenant AND d.seq = o.seq AND d.state = wanted
        LEFT JOIN market.event_payloads p ON p.tenant = o.tenant AND p.seq = o.seq
    )
    SELECT CASE WHEN NOT kept.known THEN '"missing"'::jsonb
        ELSE kept.body || jsonb_build_object('event', kept.body) END
    FROM kept
$$;

-- What the subscribers of a stored event received, with nothing hidden. Upstream records who read
-- a payload, because it holds the token that authenticated the request that emitted it. This route
-- opens a read-only transaction, so that record has to come from the layer that chooses the mode.
CREATE FUNCTION market.event_admin_reveal(t text, id text, wanted text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN o.seq IS NULL OR d.seq IS NULL THEN '"missing"'::jsonb
        ELSE jsonb_build_object('payload', jsonb_build_object(
            'data', COALESCE(p.data, jsonb_build_object('ordering_key', o.order_id)),
            'metadata', COALESCE(p.metadata, jsonb_build_object('tenant', o.tenant, 'seq', o.seq,
                'emitted_at', market.event_text(o.created_at), 'attempts', d.attempts,
                'first_attempt', market.event_text(d.first_attempt),
                'last_attempt', market.event_text(d.last_attempt)))))
    END
    FROM (SELECT 1) probe
    LEFT JOIN market.outbox o ON o.tenant = t AND o.seq::text = id
    LEFT JOIN market.event_deliveries d ON d.tenant = o.tenant AND d.seq = o.seq AND d.state = wanted
    LEFT JOIN market.event_payloads p ON p.tenant = o.tenant AND p.seq = o.seq
$$;

-- What a retry would do with the events a body selects and, with apply, does it. An event whose
-- subscribers all ran, or none of which is still registered, is left failed: queueing it would
-- record it as delivered while no subscriber ever saw it again. A preview writes nothing, so the
-- same selection read twice answers the same way.
CREATE FUNCTION market.event_admin_batch(t text, who text, body jsonb, apply boolean)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    reason CONSTANT text := 'the subscriber belongs to a worker this deployment does not run';
    plan jsonb;
    whole bigint := 0;
    ready bigint := 0;
    unsure bigint := 0;
    moved bigint := 0;
    trial bigint;
    picked bigint;
    titled text;
    chose record;
    gone text[] := '{}'::text[];
    dropped text[] := '{}'::text[];
    listed jsonb := '[]'::jsonb;
    taken jsonb := '[]'::jsonb;
    item jsonb;
BEGIN
    plan := market.event_admin_retry(t, body, false);
    IF NOT plan ? 'events' THEN
        RETURN plan;
    END IF;
    whole := COALESCE((plan ->> 'count')::bigint, 0);

    IF apply AND whole = 0 AND jsonb_typeof(body -> 'filters' -> 'id') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM market.outbox o
            WHERE o.tenant = t AND o.seq::text IN (
                SELECT named.v FROM jsonb_array_elements_text(body -> 'filters' -> 'id') named (v))
              AND (EXISTS (SELECT 1 FROM market.event_deliveries d
                        WHERE d.tenant = o.tenant AND d.seq = o.seq AND d.state = 'delivered')
                  OR EXISTS (SELECT 1 FROM market.event_discards g
                        WHERE g.tenant = o.tenant AND g.seq = o.seq))) THEN
            RETURN '"conflict"'::jsonb;
        END IF;
    END IF;

    FOR item IN SELECT run FROM jsonb_array_elements(plan -> 'events') run (run) LOOP
        picked := (item ->> 'id')::bigint;
        titled := item ->> 'name';
        trial := COALESCE((item ->> 'attempts')::bigint, 1);
        SELECT * INTO STRICT chose FROM market.event_choice(t, picked, titled);
        IF NOT chose.retryable THEN
            gone := array_cat(gone, chose.vanish);
            listed := listed || jsonb_build_array(
                jsonb_set(item, '{outcome}', '"failed"'::jsonb));
            CONTINUE;
        END IF;
        dropped := array_cat(dropped, chose.vanish);
        ready := ready + 1;
        IF chose.unverified THEN
            unsure := unsure + 1;
        END IF;
        IF NOT apply THEN
            listed := listed || jsonb_build_array(item);
            CONTINUE;
        END IF;

        INSERT INTO market.event_attempts (tenant, seq, attempt, subscriber_id, status, message)
            SELECT t, picked, trial, work.id,
                CASE WHEN work.in_process THEN 'succeeded' ELSE 'failed' END,
                CASE WHEN work.in_process THEN NULL ELSE reason END
            FROM market.event_subscribers work
            WHERE work.id = ANY(chose.keeps);
        INSERT INTO market.event_deliveries (tenant, seq, state, attempts, first_attempt,
                last_attempt, delivered_at, failed_at, completed, max_attempts)
            VALUES (t, picked, chose.outcome, trial, COALESCE(chose.first_at, CURRENT_TIMESTAMP),
                CURRENT_TIMESTAMP,
                CASE WHEN chose.outcome = 'delivered' THEN CURRENT_TIMESTAMP
                    ELSE chose.delivered_at END,
                CASE WHEN chose.outcome = 'failed' THEN CURRENT_TIMESTAMP
                    ELSE chose.failed_at END,
                COALESCE((SELECT jsonb_agg(one ORDER BY one) FROM unnest(
                        COALESCE(ARRAY(SELECT jsonb_array_elements_text(chose.done)), '{}'::text[])
                        || chose.runs) one), '[]'::jsonb),
                chose.ceiling)
            ON CONFLICT (tenant, seq) DO UPDATE SET
                state = EXCLUDED.state,
                attempts = EXCLUDED.attempts,
                last_attempt = EXCLUDED.last_attempt,
                delivered_at = EXCLUDED.delivered_at,
                failed_at = EXCLUDED.failed_at,
                completed = EXCLUDED.completed,
                max_attempts = EXCLUDED.max_attempts;
        INSERT INTO market.audit (tenant, subject, order_id, action)
            VALUES (t, who, picked::text, 'event.retry');
        moved := moved + 1;
        taken := taken || jsonb_build_array(picked::text);
    END LOOP;

    IF NOT apply THEN
        RETURN jsonb_build_object('events', listed, 'count', whole,
            'retryable_count', ready,
            'missing_subscriber_ids', to_jsonb(array(SELECT DISTINCT one FROM unnest(gone) one
                ORDER BY one)),
            'dropped_subscriber_ids', to_jsonb(array(SELECT DISTINCT one FROM unnest(dropped) one
                ORDER BY one)),
            'unverified_count', unsure);
    END IF;
    RETURN jsonb_build_object('ids', taken, 'count', whole,
        'retried_count', moved, 'skipped_count', whole - moved, 'error', NULL);
END $$;

-- Failed events deleted from the ledger. An id this tenant never held is dropped from the batch:
-- the caller asked for the events it named, and nothing says the one that is gone was ever here.
CREATE FUNCTION market.event_admin_drop(t text, who text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    named text[];
    listed text[];
BEGIN
    IF jsonb_typeof(body) <> 'object' OR body - ARRAY['ids'] <> '{}'::jsonb THEN
        RETURN '"invalid"'::jsonb;
    END IF;
    IF jsonb_typeof(body -> 'ids') <> 'array' THEN
        RETURN '"invalid"'::jsonb;
    END IF;
    named := market.event_values(body -> 'ids', 500);
    IF named IS NULL OR cardinality(named) < 1 THEN
        RETURN '"invalid"'::jsonb;
    END IF;
    SELECT array_agg(o.seq::text ORDER BY o.seq) INTO listed FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(named);
    listed := COALESCE(listed, '{}'::text[]);
    IF cardinality(listed) = 0 THEN
        RETURN '"missing"'::jsonb;
    END IF;
    IF EXISTS (SELECT 1 FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(listed)
          AND NOT EXISTS (SELECT 1 FROM market.event_deliveries d
              WHERE d.tenant = o.tenant AND d.seq = o.seq AND d.state = 'failed')) THEN
        RETURN '"conflict"'::jsonb;
    END IF;
    INSERT INTO market.event_discards (tenant, seq, subject)
        SELECT t, o.seq, who FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(listed)
        ON CONFLICT (tenant, seq) DO NOTHING;
    INSERT INTO market.audit (tenant, subject, order_id, action)
        SELECT t, who, o.seq::text, 'event.discard' FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(listed);
    DELETE FROM market.event_attempts a WHERE a.tenant = t AND a.seq::text = ANY(listed);
    DELETE FROM market.event_deliveries d WHERE d.tenant = t AND d.seq::text = ANY(listed);
    RETURN jsonb_build_object('ids', to_jsonb(listed), 'object', 'event', 'deleted', true);
END $$;
