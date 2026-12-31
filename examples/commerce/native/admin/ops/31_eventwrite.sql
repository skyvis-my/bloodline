-- Match the event-admin request grammar before selecting or locking any rows.
CREATE FUNCTION shop.event_write_values(value jsonb, accept_scalar boolean)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    chosen text[];
BEGIN
    IF accept_scalar AND jsonb_typeof(value) = 'string' THEN
        value := jsonb_build_array(value);
    END IF;
    IF jsonb_typeof(value) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(value) NOT BETWEEN 1 AND 500 THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(value) AS items(item)
        WHERE jsonb_typeof(item) <> 'string'
            OR (item #>> '{}') COLLATE "C" !~ '^[A-Za-z0-9_.*-]{1,96}$'
    ) THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT array_agg(DISTINCT item) INTO chosen
    FROM jsonb_array_elements_text(value) AS items(item);
    IF cardinality(chosen) <> jsonb_array_length(value) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN chosen;
END $$;

CREATE FUNCTION shop.event_write_bounds(value jsonb)
RETURNS timestamptz[] LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    operators CONSTANT text[] := ARRAY['$gte', '$gt', '$lte', '$lt'];
    bounds timestamptz[] := ARRAY[NULL, NULL, NULL, NULL]::timestamptz[];
    slot integer;
    stamp text;
BEGIN
    IF jsonb_typeof(value) IS DISTINCT FROM 'object' OR value = '{}'::jsonb
        OR value - operators <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    FOR slot IN 1..4 LOOP
        IF value ? operators[slot] THEN
            stamp := value ->> operators[slot];
            IF jsonb_typeof(value -> operators[slot]) <> 'string'
                OR stamp COLLATE "C" !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$' THEN
                PERFORM shop.reject(400);
            END IF;
            bounds[slot] := stamp::timestamptz;
        END IF;
    END LOOP;
    RETURN bounds;
EXCEPTION WHEN data_exception THEN
    PERFORM shop.reject(400);
    RETURN NULL;
END $$;

CREATE FUNCTION shop.event_write_candidates(
    t text, ids text[], names text[], subscribers text[], bounds timestamptz[])
RETURNS TABLE (task_id uuid, event_id text, name text, subscriber text, attempts integer, failed_at timestamptz)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT q.task_id, q.run_id, q.action, subscriber.id, q.attempts, q.available_at
    FROM critical.tasks q
    JOIN public.notification n ON n."to" = q.tenant AND n.channel = 'shop.outbox'
        AND n.resource_type IN ('order','product') AND n.deleted_at IS NULL
        AND n.trigger_type = q.action AND n.data->>'seq' = q.run_id
        AND n.resource_id = q.payload->>'order_id'
    JOIN shop.event_subscriber_registry() subscriber ON NOT subscriber.in_process
        AND (subscriber.events ? q.action OR subscriber.events ? '*')
        AND q.stream = 'event:' || subscriber.id
    WHERE q.tenant = t AND q.state = 'quarantined' AND q.failure_code IS DISTINCT FROM 'discarded'
        AND q.position = 1
        AND (ids IS NULL OR q.run_id = ANY(ids))
        AND (names IS NULL OR q.action = ANY(names))
        AND (subscribers IS NULL OR subscriber.id = ANY(subscribers))
        AND (bounds[1] IS NULL OR q.available_at >= bounds[1])
        AND (bounds[2] IS NULL OR q.available_at > bounds[2])
        AND (bounds[3] IS NULL OR q.available_at <= bounds[3])
        AND (bounds[4] IS NULL OR q.available_at < bounds[4])
    ORDER BY (n.data->>'seq')::bigint DESC
    LIMIT 500
$$;
REVOKE ALL ON FUNCTION shop.event_write_candidates(text, text[], text[], text[], timestamptz[]) FROM PUBLIC;

-- The worker owns delivery. The admin command can move a failed task back to ready
-- or suppress it, preserving the task identity used by the worker's inbox.
CREATE FUNCTION critical.admin_event_batch(t text, body jsonb, mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    filters jsonb;
    ids text[];
    names text[];
    subscribers text[];
    bounds timestamptz[];
    existing text[];
    picked jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR mode IS NULL OR mode NOT IN ('preview', 'retry', 'discard') THEN
        PERFORM shop.reject(400);
    END IF;

    IF mode = 'discard' THEN
        IF body - 'ids' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
        ids := shop.event_write_values(body -> 'ids', false);
    ELSIF body <> '{"all":true}'::jsonb THEN
        filters := body -> 'filters';
        IF body - 'filters' <> '{}'::jsonb OR jsonb_typeof(filters) IS DISTINCT FROM 'object'
            OR filters = '{}'::jsonb OR filters - ARRAY['id', 'name', 'subscriber_id', 'failed_at'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF filters ? 'id' THEN ids := shop.event_write_values(filters -> 'id', true); END IF;
        IF filters ? 'name' THEN names := shop.event_write_values(filters -> 'name', true); END IF;
        IF filters ? 'subscriber_id' THEN subscribers := shop.event_write_values(filters -> 'subscriber_id', true); END IF;
        IF filters ? 'failed_at' THEN bounds := shop.event_write_bounds(filters -> 'failed_at'); END IF;
    END IF;

    -- An id this tenant has no event for is not a failure of the request: the batch simply
    -- reports the events it found. A missing or suppressed event still fails below.
    IF ids IS NOT NULL THEN
        SELECT array_agg(DISTINCT n.data->>'seq') INTO existing
        FROM public.notification n
        WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.resource_type IN ('order','product')
            AND n.deleted_at IS NULL AND n.data->>'seq' = ANY(ids);
        IF existing IS NULL THEN PERFORM shop.reject(404); END IF;
        ids := existing;
    END IF;

    IF mode = 'preview' THEN
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'id', c.event_id, 'name', c.name, 'attempts', c.attempts + 1, 'outcome', 'failed',
            'subscribers', jsonb_build_array(jsonb_build_object('id', c.subscriber, 'status', 'blocked'))
        ) ORDER BY c.event_id::bigint DESC), '[]'::jsonb) INTO picked
        FROM shop.event_write_candidates(t, ids, names, subscribers, bounds) c;
        RETURN jsonb_build_object('events', picked, 'count', jsonb_array_length(picked));
    END IF;

    WITH locked AS MATERIALIZED (
        SELECT q.task_id
        FROM shop.event_write_candidates(t, ids, names, subscribers, bounds) c
        JOIN critical.tasks q ON q.task_id = c.task_id AND q.tenant = t
        WHERE q.state = 'quarantined' AND q.failure_code IS DISTINCT FROM 'discarded'
            AND q.available_at = c.failed_at AND q.attempts = c.attempts
        ORDER BY q.task_id
        FOR UPDATE OF q
    ), changed AS (
        UPDATE critical.tasks q
        SET state = CASE WHEN mode = 'discard' THEN 'quarantined' ELSE 'ready' END,
            first_attempt = CASE WHEN mode = 'discard' THEN q.first_attempt END,
            attempts = CASE WHEN mode = 'discard' THEN q.attempts ELSE 0 END,
            available_at = CASE WHEN mode = 'discard' THEN q.available_at ELSE clock_timestamp() END,
            failure_code = CASE WHEN mode = 'discard' THEN 'discarded' ELSE NULL END
        WHERE q.tenant = t AND q.task_id IN (SELECT task_id FROM locked)
        RETURNING q.run_id
    )
    SELECT coalesce(jsonb_agg(run_id ORDER BY
        CASE WHEN mode = 'discard' THEN run_id::bigint END,
        run_id::bigint DESC), '[]'::jsonb)
        INTO picked
    FROM changed;

    IF mode = 'discard' THEN
        IF jsonb_array_length(picked) <> cardinality(ids) THEN PERFORM shop.reject(409); END IF;
        RETURN jsonb_build_object('ids', picked, 'object', 'event', 'deleted', true);
    END IF;
    IF jsonb_array_length(picked) = 0 AND ids IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.notification n
        LEFT JOIN shop.event_subscriber_registry() subscriber ON NOT subscriber.in_process
            AND (subscriber.events ? n.trigger_type OR subscriber.events ? '*')
        LEFT JOIN critical.tasks q ON q.tenant = n."to" AND q.run_id = n.data->>'seq'
            AND q.position = 1 AND q.stream = 'event:' || subscriber.id
        WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.resource_type IN ('order','product')
            AND n.deleted_at IS NULL AND n.data->>'seq' = ANY(ids)
            AND (q.task_id IS NULL OR q.state = 'done' OR q.failure_code = 'discarded')
    ) THEN
        PERFORM shop.reject(409);
    END IF;
    RETURN jsonb_build_object('ids', picked, 'count', jsonb_array_length(picked));
END $$;

REVOKE ALL ON FUNCTION critical.admin_event_batch(text, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION critical.admin_event_batch(text, jsonb, text) TO shop;

CREATE FUNCTION shop.api_eventadmin_failed_retry_preview(
    t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT critical.admin_event_batch(t, body, 'preview')
$$;

CREATE FUNCTION shop.api_eventadmin_failed_retry(
    t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT critical.admin_event_batch(t, body, 'retry')
$$;

CREATE FUNCTION shop.api_eventadmin_failed_discard(
    t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT critical.admin_event_batch(t, body, 'discard')
$$;
