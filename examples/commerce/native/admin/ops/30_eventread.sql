CREATE FUNCTION shop.event_subscriber_registry()
RETURNS TABLE (id text, source text, events jsonb, in_process boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    VALUES ('audit-trail', 'native/sql/52_event.sql', '["*"]'::jsonb, true),
           ('inventory-webhook', 'native/worker/dispatch.sql', '["inventory.restocked"]'::jsonb, false),
           ('order-email', 'native/worker/dispatch.sql', '["order.placed"]'::jsonb, false)
$$;

CREATE FUNCTION shop.event_admin_timestamp(at timestamptz) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
$$;

CREATE FUNCTION shop.event_admin_read(t text, rid text, wanted text, form text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    response jsonb;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(404); END IF;

    -- Each event kind has at most one external subscriber in this example.
    WITH evidence AS (
        SELECT n.data->>'seq' AS id, n.trigger_type AS name,
            n.resource_id AS ordering_key, n.created_at,
            subscriber.id AS subscriber_id, subscriber.source,
            coalesce(task.attempts, 1) AS attempts, task.failure_code, task.first_attempt,
            coalesce(task.available_at, n.created_at) AS terminal_at
        FROM public.notification n
        LEFT JOIN shop.event_subscriber_registry() subscriber
            ON NOT subscriber.in_process AND subscriber.events ? n.trigger_type
        LEFT JOIN critical.tasks task ON task.tenant = n."to"
            AND task.run_id = n.data->>'seq' AND task.position = 1
            AND task.stream = 'event:' || subscriber.id
        WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.resource_type IN ('order','product')
            AND n.deleted_at IS NULL
            AND (form = 'page' OR n.data->>'seq' = rid)
            AND CASE wanted
                WHEN 'delivered' THEN subscriber.id IS NULL OR task.state = 'done'
                WHEN 'failed' THEN task.state = 'quarantined' AND task.failure_code IS DISTINCT FROM 'discarded'
                ELSE false
            END
    ), newest AS (
        SELECT evidence.*, count(*) OVER () AS total
        FROM evidence
        ORDER BY terminal_at DESC, id::bigint DESC
        LIMIT (CASE WHEN form = 'page' THEN 100 ELSE 1 END)
    ), annotated AS (
        SELECT newest.*,
            CASE WHEN wanted = 'delivered' AND subscriber_id IS NOT NULL
                THEN jsonb_build_array('audit-trail', subscriber_id)
                ELSE jsonb_build_array('audit-trail') END AS completed,
            CASE WHEN wanted = 'failed' THEN CASE failure_code
                WHEN 'lease_exhausted' THEN 'Subscriber exhausted its lease attempts'
                WHEN 'retry_exhausted' THEN 'Subscriber exhausted its retry attempts'
                ELSE 'Subscriber delivery was quarantined'
            END END AS failure
        FROM newest
    ), rendered AS (
        SELECT id, total, terminal_at,
            jsonb_build_object(
                'id', id, 'name', name, 'ordering_key', ordering_key,
                'attempts', CASE WHEN wanted = 'failed' THEN attempts END,
                'failed_attempts', CASE WHEN wanted = 'delivered' THEN greatest(attempts - 1, 0) END,
                'max_attempts', CASE WHEN subscriber_id IS NOT NULL THEN 8 END,
                'completed_subscriber_ids', completed,
                'errors', CASE WHEN failure IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(
                    jsonb_build_object('subscriber_id', subscriber_id, 'message', failure, 'stack', NULL)) END,
                'last_error', failure, 'missing_subscriber_ids', '[]'::jsonb,
                'can_retry', wanted = 'failed', 'created_at', shop.event_admin_timestamp(created_at),
                -- Critical retains terminal settlement time, but clears the last lease timestamp.
                'first_attempt', shop.event_admin_timestamp(CASE WHEN subscriber_id IS NULL THEN created_at ELSE first_attempt END),
                'last_attempt', shop.event_admin_timestamp(terminal_at), 'expires_at', NULL,
                'delivered_at', CASE WHEN wanted = 'delivered' THEN shop.event_admin_timestamp(terminal_at) END,
                'failed_at', CASE WHEN wanted = 'failed' THEN shop.event_admin_timestamp(terminal_at) END
            ) AS item,
            jsonb_build_object(
                'data', jsonb_build_object('ordering_key', '[hidden]'),
                'subscribers', CASE WHEN subscriber_id IS NULL THEN audit ELSE
                    CASE WHEN wanted = 'failed' THEN external || audit ELSE audit || external END END
            ) AS detail,
            jsonb_build_object('payload', jsonb_build_object(
                'data', jsonb_build_object('ordering_key', ordering_key),
                'metadata', jsonb_build_object(
                    'tenant', t, 'seq', id::bigint, 'emitted_at', shop.event_admin_timestamp(created_at),
                    'attempts', attempts,
                    'first_attempt', shop.event_admin_timestamp(CASE WHEN subscriber_id IS NULL THEN created_at ELSE first_attempt END),
                    'last_attempt', shop.event_admin_timestamp(terminal_at))
            )) AS payload
        FROM annotated
        CROSS JOIN LATERAL (
            SELECT jsonb_build_array(jsonb_build_object('id', 'audit-trail',
                'source', 'native/sql/52_event.sql', 'registered', true, 'status', 'succeeded',
                'error', NULL)) AS audit,
                jsonb_build_array(jsonb_build_object('id', subscriber_id,
                    'source', source, 'registered', true,
                    'status', CASE WHEN wanted = 'failed' THEN 'failed' ELSE 'succeeded' END,
                    'error', CASE WHEN failure IS NOT NULL THEN
                        jsonb_build_object('message', failure, 'stack', NULL) END)) AS external
        ) subscribers
    )
    SELECT CASE form
        WHEN 'page' THEN (
            SELECT jsonb_build_object(
                'events', coalesce(jsonb_agg(item ORDER BY terminal_at DESC, id::bigint DESC), '[]'::jsonb),
                'count', coalesce(max(total), 0), 'offset', 0, 'limit', 100)
            FROM rendered)
        WHEN 'detail' THEN (
            SELECT item || detail || jsonb_build_object('event', item || detail)
            FROM rendered)
        WHEN 'payload' THEN (SELECT payload FROM rendered)
    END INTO response;

    IF response IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN response;
END;
$$;

CREATE FUNCTION shop.api_eventadmin_delivered_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.event_admin_read(t, rid, 'delivered', 'page', body)
$$;

CREATE FUNCTION shop.api_eventadmin_delivered_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.event_admin_read(t, rid, 'delivered', 'detail', body)
$$;

CREATE FUNCTION shop.api_eventadmin_delivered_payload(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.event_admin_read(t, rid, 'delivered', 'payload', body)
$$;

CREATE FUNCTION shop.api_eventadmin_failed_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.event_admin_read(t, rid, 'failed', 'page', body)
$$;

CREATE FUNCTION shop.api_eventadmin_failed_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.event_admin_read(t, rid, 'failed', 'detail', body)
$$;

CREATE FUNCTION shop.api_eventadmin_failed_payload(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.event_admin_read(t, rid, 'failed', 'payload', body)
$$;

CREATE FUNCTION shop.api_eventadmin_subscribers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
    RETURN (
        SELECT jsonb_build_object('count', count(*), 'subscribers',
            jsonb_agg(jsonb_build_object('id', s.id, 'source', s.source, 'events', s.events,
                'in_process', s.in_process, 'registered', true,
                'failed_count', coalesce(f.failed_count, 0)) ORDER BY s.id))
        FROM shop.event_subscriber_registry() s
        LEFT JOIN (
            SELECT stream, count(*) AS failed_count
            FROM critical.tasks
            WHERE tenant = t AND stream LIKE 'event:%' AND position = 1
                AND state = 'quarantined' AND failure_code IS DISTINCT FROM 'discarded'
            GROUP BY stream
        ) f ON f.stream = 'event:' || s.id
    );
END;
$$;
