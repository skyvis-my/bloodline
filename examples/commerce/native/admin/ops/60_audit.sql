-- Checkout journals a cart ID. Other order commands journal their HTTP path.
CREATE FUNCTION shop.ops_resource_type(action text, resource text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN action = 'checkout' OR starts_with(resource,'order_')
        OR starts_with(resource,'/admin/orders/') OR starts_with(resource,'/store/orders/') THEN 'order' END
$$;

CREATE FUNCTION shop.ops_page(raw text, fallback integer, maximum integer)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF raw IS NULL THEN RETURN fallback; END IF;
    IF raw COLLATE "C" !~ '^[0-9]{1,7}$' THEN PERFORM shop.reject(400); END IF;
    IF raw::integer > maximum THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN raw::integer;
END $$;

CREATE FUNCTION shop.ops_audit_document(entry critical.journal, keys text[])
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
    FROM jsonb_each(jsonb_build_object(
        'id', entry.seq::text, 'subject', entry.subject, 'order_id', entry.resource,
        'action', entry.operation, 'created_at', entry.created_at,
        'started_at', entry.created_at, 'ended_at', entry.created_at,
        'actor_type', 'user',
        'actor_id', entry.subject, 'impersonator_id', NULL,
        'resource_type', shop.ops_resource_type(entry.operation, entry.resource),
        'resource_id', entry.resource, 'outcome', 'succeeded',
        'request', NULL, 'request_data', NULL, 'response_data', NULL, 'metadata', NULL
    )) AS f
    WHERE f.key = ANY(keys) OR keys IS NULL;
$$;

CREATE FUNCTION shop.ops_audit_filter(query jsonb, name text, width integer)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    items text[];
BEGIN
    IF jsonb_typeof(query -> name) = 'array' AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(query -> name) item WHERE jsonb_typeof(item) <> 'string'
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT coalesce(array_agg(value), '{}') INTO items
    FROM (
        SELECT value FROM jsonb_array_elements_text(
            CASE jsonb_typeof(query -> name)
                WHEN 'array' THEN query -> name
                WHEN 'string' THEN jsonb_build_array(query -> name)
                ELSE '[]'::jsonb
            END
        )
        UNION ALL
        SELECT e.value FROM jsonb_each_text(query) e
        WHERE e.key ~ ('^' || name || '\[(0|[1-9]|[12][0-9]|3[01])?\]$')
    ) AS picked;
    IF cardinality(items) > 32 OR EXISTS (
        SELECT 1 FROM unnest(items) AS item
        WHERE item IS NULL OR octet_length(item) > width OR item COLLATE "C" !~ '^[A-Za-z0-9._:@~-]+$'
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN items;
END $$;

CREATE FUNCTION shop.ops_audit_bound(raw text)
RETURNS timestamptz LANGUAGE plpgsql STABLE STRICT SET search_path = pg_catalog AS $$
BEGIN
    IF raw COLLATE "C" !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:([0-5][0-9]|60)([.][0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN raw::timestamptz;
EXCEPTION WHEN data_exception THEN
    PERFORM shop.reject(400);
    RETURN NULL;
END $$;

-- The caller supplies identity from the guarded admin route. Expose only the tenant's projection.
CREATE FUNCTION shop.ops_audit_read(t text, rid text, body jsonb, single_entry boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    raw_fields text := body->>'fields';
    fields text[];
    available CONSTANT text[] := ARRAY[
        'id', 'subject', 'order_id', 'action', 'created_at', 'started_at', 'ended_at',
        'actor_type', 'actor_id', 'impersonator_id', 'resource_type', 'resource_id',
        'outcome', 'request', 'request_data', 'response_data', 'metadata',
        'request.method', 'request.route', 'request.path', 'request.status_code',
        'request.request_id', 'request.ip_address', 'request.user_agent'
    ];
    raw_order text := coalesce(body->>'order', '-started_at');
    take integer;
    skip integer;
    actions text[];
    actors text[];
    outcomes text[];
    types text[];
    resources text[];
    after_at timestamptz;
    from_at timestamptz;
    before_at timestamptz;
    to_at timestamptz;
    selected jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 2048
        OR EXISTS (
            SELECT 1 FROM jsonb_each(body) e
            WHERE (jsonb_typeof(e.value) <> 'string' AND NOT (
                       jsonb_typeof(e.value) = 'array' AND
                       e.key IN ('action', 'actor_type', 'outcome', 'resource_type', 'resource_id')
                   ))
                OR (e.key <> 'fields' AND (
                    single_entry OR (e.key NOT IN ('limit', 'offset', 'order',
                        'started_at[$gt]', 'started_at[$gte]', 'started_at[$lt]', 'started_at[$lte]')
                        AND e.key !~ '^(action|actor_type|outcome|resource_type|resource_id)(\[(0|[1-9]|[12][0-9]|3[01])?\])?$')
                ))
        ) THEN
        PERFORM shop.reject(400);
    END IF;

    IF raw_fields IS NOT NULL THEN
        fields := string_to_array(CASE WHEN left(raw_fields, 1) IN ('+', ' ')
            THEN substr(raw_fields, 2) ELSE raw_fields END, ',');
        IF cardinality(fields) = 0 OR NOT fields <@ available OR cardinality(fields) <> (
            SELECT count(DISTINCT key) FROM unnest(fields) AS key
        ) THEN
            PERFORM shop.reject(400);
        END IF;
        IF left(raw_fields, 1) IN ('+', ' ') THEN
            fields := NULL;
        ELSIF EXISTS (SELECT 1 FROM unnest(fields) key WHERE key LIKE 'request.%') THEN
            fields := array_append(fields, 'request');
        END IF;
    END IF;

    -- A request that names nothing is the tenant trail, not a full record: the order-scoped
    -- columns the read path exposes, matching the default limit and id tie-break below.
    IF fields IS NULL AND body = '{}'::jsonb THEN
        fields := ARRAY['id', 'subject', 'order_id', 'action', 'created_at'];
    END IF;

    IF single_entry THEN
        IF rid COLLATE "C" !~ '^[1-9][0-9]{0,18}$' THEN PERFORM shop.reject(404); END IF;
        IF rid::numeric > 9223372036854775807 THEN
            PERFORM shop.reject(404);
        END IF;
        SELECT shop.ops_audit_document(j, fields) INTO selected
        FROM critical.journal j
        WHERE j.tenant = t AND j.seq = rid::bigint;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        RETURN jsonb_build_object('audit_log', selected);
    END IF;

    IF raw_order NOT IN ('started_at', '-started_at', 'id', '-id') THEN
        PERFORM shop.reject(400);
    END IF;
    take := shop.ops_page(body->>'limit', CASE WHEN body = '{}'::jsonb THEN 100 ELSE 20 END, 100);
    skip := shop.ops_page(body->>'offset', 0, 1000000);
    actions := shop.ops_audit_filter(body, 'action', 128);
    actors := shop.ops_audit_filter(body, 'actor_type', 64);
    outcomes := shop.ops_audit_filter(body, 'outcome', 64);
    types := shop.ops_audit_filter(body, 'resource_type', 64);
    resources := shop.ops_audit_filter(body, 'resource_id', 96);
    IF NOT actors <@ ARRAY['user', 'api-key', 'anonymous']
        OR NOT outcomes <@ ARRAY['succeeded', 'failed', 'denied'] THEN
        PERFORM shop.reject(400);
    END IF;
    after_at := shop.ops_audit_bound(body->>'started_at[$gt]');
    from_at := shop.ops_audit_bound(body->>'started_at[$gte]');
    before_at := shop.ops_audit_bound(body->>'started_at[$lt]');
    to_at := shop.ops_audit_bound(body->>'started_at[$lte]');

    WITH matched AS (
        SELECT j AS entry, j.seq, j.created_at,
            CASE WHEN raw_order = 'started_at' THEN j.created_at END AS oldest,
            CASE WHEN raw_order = '-started_at' THEN j.created_at END AS newest,
            CASE WHEN raw_order = '-id' OR body = '{}'::jsonb THEN j.seq END AS reverse_seq
        FROM critical.journal j
        WHERE j.tenant = t
            AND (cardinality(actions) = 0 OR j.operation = ANY(actions))
            AND (cardinality(actors) = 0 OR 'user' = ANY(actors))
            AND (cardinality(outcomes) = 0 OR 'succeeded' = ANY(outcomes))
            AND (cardinality(types) = 0 OR
                 (shop.ops_resource_type(j.operation, j.resource)) = ANY(types))
            AND (cardinality(resources) = 0 OR j.resource = ANY(resources))
            AND (after_at IS NULL OR j.created_at > after_at)
            AND (from_at IS NULL OR j.created_at >= from_at)
            AND (before_at IS NULL OR j.created_at < before_at)
            AND (to_at IS NULL OR j.created_at <= to_at)
    ), page AS (
        SELECT entry, oldest, newest, reverse_seq, seq FROM matched
        ORDER BY oldest, newest DESC, reverse_seq DESC, seq LIMIT take OFFSET skip
    )
    SELECT jsonb_build_object('audit_logs', coalesce((
            SELECT jsonb_agg(shop.ops_audit_document(entry, fields)
                ORDER BY oldest, newest DESC, reverse_seq DESC, seq) FROM page
        ), '[]'::jsonb), 'count', (SELECT count(*) FROM matched), 'limit', take, 'offset', skip)
    INTO selected;
    RETURN selected;
END $$;

CREATE FUNCTION shop.api_get_audit_logs(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.ops_audit_read(t, rid, body, false);
$$;

CREATE FUNCTION shop.api_get_audit_logs_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.ops_audit_read(t, rid, body, true);
$$;

CREATE FUNCTION shop.ops_queue_entries(t text)
RETURNS TABLE (
    seq bigint, name text, ordering_key text, created_at timestamptz, due_at timestamptz,
    state text, attempts integer
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT (n.data->>'seq')::bigint AS seq, n.trigger_type, n.resource_id, n.created_at,
        q.available_at, CASE
            WHEN q.state = 'quarantined' THEN 'failed'
            WHEN q.state = 'leased' AND q.available_at > now() THEN 'delivering'
            WHEN q.attempts > 0 THEN 'retrying'
            WHEN q.available_at > now() THEN 'scheduled'
            ELSE 'ready'
        END, q.attempts
    FROM public.notification n
    JOIN shop.event_subscriber_registry() s
      ON NOT s.in_process AND (s.events ? n.trigger_type OR s.events ? '*')
    JOIN critical.tasks q
      ON q.tenant = t AND q.run_id = n.data->>'seq' AND q.position = 1 AND q.action = n.trigger_type
      AND q.stream = 'event:' || s.id
    WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.deleted_at IS NULL
      AND q.state IN ('ready', 'leased', 'quarantined')
      AND q.failure_code IS DISTINCT FROM 'discarded';
$$;

CREATE FUNCTION shop.api_get_events_queue(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    take integer;
    skip integer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 256
        OR body - ARRAY['limit', 'offset'] <> '{}'::jsonb
        OR EXISTS (SELECT 1 FROM jsonb_each(body) e WHERE jsonb_typeof(e.value) <> 'string') THEN
        PERFORM shop.reject(400);
    END IF;
    take := shop.ops_page(body->>'limit', 100, 100);
    skip := shop.ops_page(body->>'offset', 0, 1000000);
    RETURN (
        WITH pending AS (
            SELECT * FROM shop.ops_queue_entries(t) WHERE state <> 'failed'
        ), page AS (
            SELECT * FROM pending ORDER BY seq LIMIT take OFFSET skip
        )
        SELECT jsonb_build_object('limit', take, 'offset', skip,
            'count', (SELECT count(*) FROM pending), 'events', coalesce(jsonb_agg(
                jsonb_build_object('id', p.seq::text, 'name', p.name, 'ordering_key', p.ordering_key,
                    'created_at', p.created_at, 'due_at', p.due_at, 'state', p.state,
                    'attempts', p.attempts, 'max_attempts', 8) ORDER BY p.seq), '[]'::jsonb))
        FROM page p
    );
END $$;

CREATE FUNCTION shop.api_get_events_summary(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('summary', jsonb_build_object(
        'states', jsonb_build_object(
            'ready', count(*) FILTER (WHERE e.state = 'ready'),
            'delivering', count(*) FILTER (WHERE e.state = 'delivering'),
            'retrying', count(*) FILTER (WHERE e.state = 'retrying'),
            'scheduled', count(*) FILTER (WHERE e.state = 'scheduled'),
            'blocked', 0, 'held', 0),
        'oldest_ready_ms', (extract(epoch FROM now() - min(e.created_at)
            FILTER (WHERE e.state = 'ready')) * 1000)::bigint,
        'failed', count(*) FILTER (WHERE e.state = 'failed'),
        'failed_event_names', coalesce(jsonb_agg(DISTINCT e.name ORDER BY e.name)
            FILTER (WHERE e.state = 'failed'), '[]'::jsonb),
        'delivered_retention_minutes', NULL))
    FROM shop.ops_queue_entries(t) e;
$$;

REVOKE ALL ON FUNCTION shop.ops_audit_read(text, text, jsonb, boolean),
    shop.ops_queue_entries(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shop.ops_audit_read(text, text, jsonb, boolean),
    shop.ops_queue_entries(text) TO shop;
