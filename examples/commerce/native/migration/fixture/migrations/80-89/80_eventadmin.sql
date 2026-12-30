
SET search_path = market, pg_catalog;

CREATE UNIQUE INDEX IF NOT EXISTS outbox_tenant_seq_key ON market.outbox (tenant, seq);

CREATE TABLE market.event_subscribers (
    id         text PRIMARY KEY,
    source     text NOT NULL,
    events     jsonb NOT NULL,
    in_process boolean NOT NULL,
    CHECK (btrim(id) <> '' AND octet_length(id) <= 96),
    CHECK (btrim(source) <> '' AND octet_length(source) <= 512),
    CHECK (jsonb_typeof(events) = 'array'
        AND events::text ~ '^\[\s*"[A-Za-z0-9_.*-]{1,96}"(\s*,\s*"[A-Za-z0-9_.*-]{1,96}"){0,31}\s*\]$')
);

INSERT INTO market.event_subscribers (id, source, events, in_process) VALUES
    ('audit-trail', 'market/subscribe/audit', '["*"]', true),
    ('inventory-webhook', 'market/subscribe/inventory-webhook', '["inventory.restocked"]', false),
    ('order-email', 'market/subscribe/order-email', '["order.placed"]', false);

CREATE TABLE market.event_deliveries (
    tenant        text   NOT NULL,
    seq           bigint NOT NULL,
    state         text   NOT NULL,
    attempts      bigint NOT NULL CHECK (attempts > 0),
    first_attempt timestamptz NOT NULL,
    last_attempt  timestamptz NOT NULL,
    delivered_at  timestamptz,
    failed_at     timestamptz,
    completed     jsonb  NOT NULL DEFAULT '[]',
    PRIMARY KEY (tenant, seq),
    FOREIGN KEY (tenant, seq) REFERENCES market.outbox (tenant, seq) ON DELETE CASCADE,
    CHECK (state IN ('delivered', 'failed')),
    CHECK (btrim(tenant) <> ''),
    CHECK (jsonb_typeof(completed) = 'array'),
    CHECK ((state <> 'delivered' OR delivered_at IS NOT NULL)
        AND (state <> 'failed' OR failed_at IS NOT NULL)),
    CHECK (delivered_at IS NULL OR delivered_at >= first_attempt),
    CHECK (failed_at IS NULL OR failed_at >= first_attempt),
    CHECK (last_attempt >= first_attempt)
);

CREATE INDEX event_deliveries_delivered ON market.event_deliveries (tenant, delivered_at DESC, seq DESC)
    WHERE state = 'delivered';
CREATE INDEX event_deliveries_failed ON market.event_deliveries (tenant, failed_at DESC, seq DESC)
    WHERE state = 'failed';

CREATE TABLE market.event_attempts (
    tenant        text   NOT NULL,
    seq           bigint NOT NULL,
    attempt       bigint NOT NULL CHECK (attempt > 0),
    subscriber_id text   NOT NULL,
    status        text   NOT NULL,
    message       text,
    stack         text,
    at            timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, seq, attempt, subscriber_id),
    FOREIGN KEY (tenant, seq) REFERENCES market.outbox (tenant, seq) ON DELETE CASCADE,
    CHECK (status IN ('succeeded', 'failed')),
    CHECK (btrim(subscriber_id) <> '' AND octet_length(subscriber_id) <= 96),
    CHECK ((status = 'succeeded') = (message IS NULL)),
    CHECK (message IS NULL OR octet_length(message) <= 1024),
    CHECK (stack IS NULL)
);

CREATE INDEX event_attempts_subscriber ON market.event_attempts (tenant, subscriber_id, status);

CREATE TABLE market.event_discards (
    tenant       text   NOT NULL,
    seq          bigint NOT NULL,
    subject      text   NOT NULL,
    discarded_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, seq),
    FOREIGN KEY (tenant, seq) REFERENCES market.outbox (tenant, seq) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND octet_length(subject) <= 150)
);

CREATE FUNCTION market.event_mask(value jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF jsonb_typeof(value) IN ('null', 'boolean') THEN
        RETURN value;
    END IF;
    IF jsonb_typeof(value) = 'array' THEN
        RETURN COALESCE((SELECT jsonb_agg(market.event_mask(e.value))
            FROM jsonb_array_elements(value) e), '[]'::jsonb);
    END IF;
    IF jsonb_typeof(value) = 'object' THEN
        RETURN COALESCE((SELECT jsonb_object_agg(e.key, market.event_mask(e.value))
            FROM jsonb_each(value) e), '{}'::jsonb);
    END IF;
    IF jsonb_typeof(value) = 'string'
        AND value #>> '{}' ~ '^[a-z]+(_[a-z]+)*_[0-9A-HJKMNP-TV-Z]{26}$' THEN
        RETURN value;
    END IF;
    RETURN '"[hidden]"'::jsonb;
END $$;

CREATE FUNCTION market.event_admin_failures(t text, s bigint)
RETURNS TABLE (subscriber_id text, message text, stack text)
LANGUAGE sql STABLE AS $$
    SELECT a.subscriber_id, a.message, a.stack
    FROM market.event_attempts a
    WHERE a.tenant = t AND a.seq = s AND a.status = 'failed'
      AND a.attempt = (SELECT max(late.attempt) FROM market.event_attempts late
          WHERE late.tenant = t AND late.seq = s AND late.status = 'failed')
$$;

CREATE FUNCTION market.event_admin_errors(t text, s bigint) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'subscriber_id', f.subscriber_id, 'message', f.message, 'stack', f.stack)
            ORDER BY f.subscriber_id), '[]'::jsonb)
    FROM market.event_admin_failures(t, s) f
$$;

CREATE FUNCTION market.event_admin_event(d market.event_deliveries, o market.outbox) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'id', o.seq::text,
        'name', o.kind,
        'attempts', d.attempts,
        'first_attempt', d.first_attempt,
        'last_attempt', d.last_attempt,
        'delivered_at', d.delivered_at,
        'failed_at', d.failed_at,
        'completed_subscriber_ids', d.completed,
        'errors', market.event_admin_errors(d.tenant, d.seq),
        'data', market.event_mask(jsonb_build_object('ordering_key', o.order_id)))
$$;

CREATE FUNCTION market.event_admin_runs(t text, s bigint, name text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH outcome AS (
        SELECT d.state, d.completed FROM market.event_deliveries d WHERE d.tenant = t AND d.seq = s
    ), failed AS (
        SELECT f.subscriber_id AS id, jsonb_build_object('message', f.message, 'stack', f.stack) AS error
        FROM market.event_admin_failures(t, s) f
    ), queued AS (
        SELECT sub.id, sub.source FROM market.event_subscribers sub
        WHERE jsonb_exists_any(sub.events, ARRAY[name, '*'])
    )
    SELECT COALESCE(jsonb_agg(r.run ORDER BY r.ord, r.run ->> 'id'), '[]'::jsonb)
    FROM (
        SELECT CASE
                   WHEN jsonb_exists(outcome.completed, q.id) THEN 2 - (outcome.state = 'delivered')::int
                   WHEN f.id IS NULL THEN 1 + (outcome.state = 'delivered')::int
                   ELSE 0
               END AS ord,
           jsonb_build_object('id', q.id, 'source', q.source, 'registered', true,
               'status', CASE
                   WHEN jsonb_exists(outcome.completed, q.id) THEN 'succeeded'
                   WHEN f.id IS NULL THEN 'not_run'
                   ELSE 'failed'
               END,
               'error', f.error) AS run
        FROM queued q
        CROSS JOIN outcome
        LEFT JOIN failed f ON f.id = q.id
        UNION ALL
        SELECT 0, jsonb_build_object('id', f.id, 'source', NULL, 'registered', false,
            'status', 'failed', 'error', f.error)
        FROM failed f
        WHERE NOT EXISTS (SELECT 1 FROM market.event_subscribers sub WHERE sub.id = f.id)
    ) r
$$;

CREATE FUNCTION market.event_admin_list(t text, wanted text, widest bigint) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'events', COALESCE((SELECT jsonb_agg(front.item ORDER BY front.then DESC, front.seq DESC)
            FROM (SELECT d.seq,
                    CASE WHEN d.state = 'delivered' THEN d.delivered_at ELSE d.failed_at END AS then,
                    market.event_admin_event(d, o) AS item
                  FROM market.event_deliveries d
                  JOIN market.outbox o ON o.tenant = d.tenant AND o.seq = d.seq
                  WHERE d.tenant = t AND d.state = wanted
                  ORDER BY 2 DESC NULLS LAST, d.seq DESC
                  LIMIT widest) front), '[]'::jsonb),
        'count', (SELECT count(*) FROM market.event_deliveries d2
            WHERE d2.tenant = t AND d2.state = wanted),
        'offset', 0,
        'limit', widest)
$$;

CREATE FUNCTION market.event_admin_get(t text, id text, wanted text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN o.seq IS NULL OR d.seq IS NULL THEN '"missing"'::jsonb
        ELSE jsonb_set(market.event_admin_event(d, o), '{subscribers}',
            market.event_admin_runs(o.tenant, o.seq, o.kind))
    END
    FROM (SELECT 1) probe
    LEFT JOIN market.outbox o ON o.tenant = t AND o.seq::text = id
    LEFT JOIN market.event_deliveries d ON d.tenant = o.tenant AND d.seq = o.seq AND d.state = wanted
$$;

CREATE FUNCTION market.event_admin_payload(t text, id text, wanted text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN o.seq IS NULL OR d.seq IS NULL THEN '"missing"'::jsonb
        ELSE jsonb_build_object('payload', jsonb_build_object(
            'data', jsonb_build_object('ordering_key', o.order_id),
            'metadata', jsonb_build_object('tenant', o.tenant, 'seq', o.seq, 'emitted_at', o.created_at,
                'attempts', d.attempts, 'first_attempt', d.first_attempt,
                'last_attempt', d.last_attempt)))
    END
    FROM (SELECT 1) probe
    LEFT JOIN market.outbox o ON o.tenant = t AND o.seq::text = id
    LEFT JOIN market.event_deliveries d ON d.tenant = o.tenant AND d.seq = o.seq AND d.state = wanted
$$;

CREATE FUNCTION market.event_admin_subscribers(t text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH counted AS (
        SELECT a.subscriber_id AS id, count(DISTINCT a.seq) AS failed_count
        FROM market.event_attempts a
        JOIN market.event_deliveries d ON d.tenant = a.tenant AND d.seq = a.seq
        WHERE a.tenant = t AND a.status = 'failed' AND d.state = 'failed'
        GROUP BY a.subscriber_id
    ), named AS (
        SELECT jsonb_build_object('id', s.id, 'source', s.source, 'events', s.events,
            'in_process', s.in_process, 'registered', true,
            'failed_count', COALESCE(c.failed_count, 0)) AS row
        FROM market.event_subscribers s
        LEFT JOIN counted c ON c.id = s.id
        UNION ALL
        SELECT jsonb_build_object('id', c.id, 'source', NULL, 'events', '[]'::jsonb,
            'in_process', false, 'registered', false, 'failed_count', c.failed_count)
        FROM counted c
        WHERE NOT EXISTS (SELECT 1 FROM market.event_subscribers s WHERE s.id = c.id)
    ), listed AS (
        SELECT COALESCE(jsonb_agg(row ORDER BY row ->> 'id'), '[]'::jsonb) AS rows FROM named
    )
    SELECT jsonb_build_object('subscribers', listed.rows, 'count', jsonb_array_length(listed.rows))
    FROM listed
$$;

CREATE FUNCTION market.event_ident(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(value ~ '^[A-Za-z0-9_.*-]{1,96}$', false)
$$;

CREATE FUNCTION market.event_values(value jsonb, widest integer) RETURNS text[]
LANGUAGE plpgsql STABLE AS $$
DECLARE
    item jsonb;
    named text[] := '{}';
BEGIN
    IF value IS NULL THEN
        RETURN named;
    END IF;
    IF jsonb_typeof(value) = 'string' THEN
        RETURN CASE WHEN market.event_ident(value #>> '{}') THEN ARRAY[value #>> '{}'] END;
    END IF;
    IF jsonb_typeof(value) <> 'array' OR jsonb_array_length(value) < 1
        OR jsonb_array_length(value) > widest THEN
        RETURN NULL;
    END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(value) LOOP
        IF jsonb_typeof(item) <> 'string' OR NOT market.event_ident(item #>> '{}')
            OR (item #>> '{}') = ANY(named) THEN
            RETURN NULL;
        END IF;
        named := array_append(named, item #>> '{}');
    END LOOP;
    RETURN named;
END $$;

CREATE FUNCTION market.event_stamp(value jsonb) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN jsonb_typeof(value) = 'string'
        AND value #>> '{}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$'
        THEN value #>> '{}' END
$$;

CREATE FUNCTION market.event_bounds(value jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    names CONSTANT text[] := ARRAY['$gte', '$gt', '$lte', '$lt'];
    taken text[];
BEGIN
    IF jsonb_typeof(value) <> 'object' OR value - names <> '{}'::jsonb THEN
        RETURN NULL;
    END IF;
    taken := ARRAY[market.event_stamp(value -> '$gte'), market.event_stamp(value -> '$gt'),
        market.event_stamp(value -> '$lte'), market.event_stamp(value -> '$lt')];
    FOR at IN 1..4 LOOP
        IF jsonb_exists(value, names[at]) AND taken[at] IS NULL THEN
            RETURN NULL;
        END IF;
    END LOOP;
    RETURN CASE WHEN array_lower(array_remove(taken, NULL), 1) IS NULL THEN NULL ELSE taken END;
END $$;

CREATE FUNCTION market.event_admin_retry(t text, body jsonb, apply boolean) RETURNS jsonb
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    invalid CONSTANT jsonb := '"invalid"'::jsonb;
    missing CONSTANT jsonb := '"missing"'::jsonb;
    conflict CONSTANT jsonb := '"conflict"'::jsonb;
    reason CONSTANT text := 'the subscriber belongs to a worker this deployment does not run';
    filters jsonb;
    narrowed boolean := false;
    ids text[];
    names text[];
    subs text[];
    bounds text[];
    event record;
    completed text[];
    taken text[];
    turned text[];
    attempt_no bigint;
    outcome text;
    settled bigint := 0;
    listed bigint := 0;
    total bigint := 0;
    done jsonb := '[]'::jsonb;
    shown jsonb := '[]'::jsonb;
BEGIN
    IF jsonb_typeof(body) <> 'object' OR NOT jsonb_exists_any(body, ARRAY['filters', 'all'])
        OR body - ARRAY['filters', 'all'] <> '{}'::jsonb
        OR (jsonb_exists(body, 'filters') AND jsonb_exists(body, 'all')) THEN
        RETURN invalid;
    END IF;
    IF jsonb_exists(body, 'all') THEN
        IF jsonb_typeof(body -> 'all') <> 'boolean' OR (body -> 'all')::text <> 'true' THEN
            RETURN invalid;
        END IF;
    ELSE
        filters := body -> 'filters';
        IF jsonb_typeof(filters) <> 'object'
            OR filters - ARRAY['id', 'name', 'subscriber_id', 'failed_at'] <> '{}'::jsonb THEN
            RETURN invalid;
        END IF;
        IF jsonb_exists(filters, 'id') THEN
            ids := market.event_values(filters -> 'id', 500);
            narrowed := true;
        END IF;
        IF jsonb_exists(filters, 'name') THEN
            names := market.event_values(filters -> 'name', 500);
            narrowed := true;
        END IF;
        IF jsonb_exists(filters, 'subscriber_id') THEN
            subs := market.event_values(filters -> 'subscriber_id', 500);
            narrowed := true;
        END IF;
        IF jsonb_exists(filters, 'failed_at') THEN
            bounds := market.event_bounds(filters -> 'failed_at');
            narrowed := true;
        END IF;
        IF (jsonb_exists(filters, 'id') AND ids IS NULL)
            OR (jsonb_exists(filters, 'name') AND names IS NULL)
            OR (jsonb_exists(filters, 'subscriber_id') AND subs IS NULL)
            OR (jsonb_exists(filters, 'failed_at') AND bounds IS NULL) THEN
            RETURN invalid;
        END IF;
        IF NOT narrowed THEN
            RETURN invalid;
        END IF;
    END IF;

    IF ids IS NOT NULL THEN
        SELECT count(*) INTO listed FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(ids);
        IF listed = 0 THEN
            RETURN missing;
        END IF;
    END IF;

    FOR event IN
        SELECT o.seq, o.kind, d.attempts, d.completed, d.first_attempt, d.delivered_at, d.failed_at
        FROM market.outbox o
        LEFT JOIN market.event_deliveries d ON d.tenant = o.tenant AND d.seq = o.seq
        WHERE o.tenant = t
          AND NOT EXISTS (SELECT 1 FROM market.event_discards x
              WHERE x.tenant = o.tenant AND x.seq = o.seq)
          AND (ids IS NULL OR o.seq::text = ANY(ids))
          AND (names IS NULL OR o.kind = ANY(names))
          AND (subs IS NULL OR EXISTS (SELECT 1 FROM market.event_attempts a
                  WHERE a.tenant = o.tenant AND a.seq = o.seq AND a.status = 'failed'
                    AND a.subscriber_id = ANY(subs)))
          AND (bounds IS NULL OR (
                  (bounds[1] IS NULL OR d.failed_at >= bounds[1]::timestamptz)
              AND (bounds[2] IS NULL OR d.failed_at > bounds[2]::timestamptz)
              AND (bounds[3] IS NULL OR d.failed_at <= bounds[3]::timestamptz)
              AND (bounds[4] IS NULL OR d.failed_at < bounds[4]::timestamptz)))
          AND (d.seq IS NULL OR d.state = 'failed')
        ORDER BY o.seq DESC
        LIMIT 500
    LOOP
        completed := COALESCE(ARRAY(SELECT jsonb_array_elements_text(event.completed)), '{}');
        SELECT array_agg(s.id ORDER BY s.id) INTO taken FROM market.event_subscribers s
        WHERE jsonb_exists_any(s.events, ARRAY[event.kind, '*']) AND s.in_process
          AND NOT (s.id = ANY(completed));
        SELECT array_agg(s.id ORDER BY s.id) INTO turned FROM market.event_subscribers s
        WHERE jsonb_exists_any(s.events, ARRAY[event.kind, '*']) AND NOT s.in_process
          AND NOT (s.id = ANY(completed));
        taken := COALESCE(taken, '{}');
        turned := COALESCE(turned, '{}');
        outcome := CASE WHEN cardinality(turned) = 0 THEN 'delivered' ELSE 'failed' END;
        total := total + 1;
        shown := shown || jsonb_build_array(jsonb_build_object(
            'id', event.seq::text, 'name', event.kind,
            'attempts', COALESCE(event.attempts, 0) + 1, 'outcome', outcome,
            'subscribers', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                        'id', s.id, 'status', CASE WHEN s.in_process THEN 'pending' ELSE 'blocked' END)
                        ORDER BY s.id)
                    FROM market.event_subscribers s
                    WHERE jsonb_exists_any(s.events, ARRAY[event.kind, '*'])
                      AND NOT (s.id = ANY(completed))), '[]'::jsonb)));
        IF NOT apply THEN
            CONTINUE;
        END IF;
        attempt_no := COALESCE(event.attempts, 0) + 1;
        INSERT INTO market.event_attempts (tenant, seq, attempt, subscriber_id, status, message)
            SELECT t, event.seq, attempt_no, s.id,
                CASE WHEN s.in_process THEN 'succeeded' ELSE 'failed' END,
                CASE WHEN s.in_process THEN NULL ELSE reason END
            FROM market.event_subscribers s
            WHERE jsonb_exists_any(s.events, ARRAY[event.kind, '*'])
              AND NOT (s.id = ANY(completed));
        INSERT INTO market.event_deliveries (tenant, seq, state, attempts, first_attempt, last_attempt,
                delivered_at, failed_at, completed)
            VALUES (t, event.seq, outcome, attempt_no, COALESCE(event.first_attempt, CURRENT_TIMESTAMP),
                CURRENT_TIMESTAMP,
                CASE WHEN outcome = 'delivered' THEN CURRENT_TIMESTAMP ELSE event.delivered_at END,
                CASE WHEN outcome = 'failed' THEN CURRENT_TIMESTAMP ELSE event.failed_at END,
                COALESCE((SELECT jsonb_agg(one ORDER BY one) FROM unnest(completed || taken) one),
                    '[]'::jsonb))
            ON CONFLICT (tenant, seq) DO UPDATE SET
                state = EXCLUDED.state,
                attempts = EXCLUDED.attempts,
                last_attempt = EXCLUDED.last_attempt,
                delivered_at = EXCLUDED.delivered_at,
                failed_at = EXCLUDED.failed_at,
                completed = EXCLUDED.completed;
        done := done || jsonb_build_array(event.seq::text);
    END LOOP;

    IF NOT apply THEN
        RETURN jsonb_build_object('events', shown, 'count', total);
    END IF;
    IF total = 0 AND ids IS NOT NULL THEN
        SELECT count(*) INTO settled FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(ids)
          AND (EXISTS (SELECT 1 FROM market.event_deliveries d
                    WHERE d.tenant = o.tenant AND d.seq = o.seq AND d.state = 'delivered')
              OR EXISTS (SELECT 1 FROM market.event_discards x
                    WHERE x.tenant = o.tenant AND x.seq = o.seq));
        IF settled > 0 THEN
            RETURN conflict;
        END IF;
    END IF;
    RETURN jsonb_build_object('ids', done, 'count', total);
END $$;

CREATE FUNCTION market.event_admin_discard(t text, who text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    invalid CONSTANT jsonb := '"invalid"'::jsonb;
    missing CONSTANT jsonb := '"missing"'::jsonb;
    conflict CONSTANT jsonb := '"conflict"'::jsonb;
    listed text[];
    known bigint := 0;
    refused bigint := 0;
BEGIN
    IF jsonb_typeof(body) <> 'object' OR body - ARRAY['ids'] <> '{}'::jsonb THEN
        RETURN invalid;
    END IF;
    IF jsonb_typeof(body -> 'ids') <> 'array' THEN
        RETURN invalid;
    END IF;
    listed := market.event_values(body -> 'ids', 500);
    IF listed IS NULL OR cardinality(listed) < 1 THEN
        RETURN invalid;
    END IF;
    SELECT count(*) INTO known FROM market.outbox o
    WHERE o.tenant = t AND o.seq::text = ANY(listed);
    IF known < cardinality(listed) THEN
        RETURN missing;
    END IF;
    SELECT count(*) INTO refused FROM market.outbox o
    WHERE o.tenant = t AND o.seq::text = ANY(listed)
      AND NOT EXISTS (SELECT 1 FROM market.event_deliveries d
          WHERE d.tenant = o.tenant AND d.seq = o.seq AND d.state = 'failed');
    IF refused > 0 THEN
        RETURN conflict;
    END IF;
    INSERT INTO market.event_discards (tenant, seq, subject)
        SELECT t, o.seq, who FROM market.outbox o
        WHERE o.tenant = t AND o.seq::text = ANY(listed)
        ON CONFLICT (tenant, seq) DO NOTHING;
    DELETE FROM market.event_attempts a WHERE a.tenant = t AND a.seq::text = ANY(listed);
    DELETE FROM market.event_deliveries d WHERE d.tenant = t AND d.seq::text = ANY(listed);
    RETURN jsonb_build_object(
        'ids', COALESCE((SELECT jsonb_agg(o.seq::text ORDER BY o.seq) FROM market.outbox o
            WHERE o.tenant = t AND o.seq::text = ANY(listed)), '[]'::jsonb),
        'object', 'event', 'deleted', true);
END $$;
