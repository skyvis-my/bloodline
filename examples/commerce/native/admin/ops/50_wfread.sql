CREATE FUNCTION shop.api_wf_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    RETURN (
        WITH matches AS NOT MATERIALIZED (
            SELECT e.id, e.workflow_id, e.transaction_id, e.state, e.execution->'version' AS version,
                   e.created_at, e.updated_at
            FROM public.workflow_execution e
            WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = 'order-review'
        ), page AS (
            SELECT * FROM matches ORDER BY created_at DESC, id LIMIT 100
        )
        SELECT jsonb_build_object(
            'workflow_executions', coalesce(jsonb_agg(to_jsonb(page) ORDER BY created_at DESC, id), '[]'::jsonb),
            'count', (SELECT count(*) FROM matches), 'limit', 100, 'offset', 0)
        FROM page
    );
END $$;

CREATE FUNCTION shop.wf_detail(t text, run_key text, tx text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    entry public.workflow_execution;
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    SELECT e.* INTO entry
    FROM public.workflow_execution e
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = 'order-review'
      AND ((tx = '' AND e.id = run_key)
        OR (tx <> '' AND e.workflow_id = run_key AND e.transaction_id = tx))
    ORDER BY e.created_at DESC, e.id, e.run_id
    LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    RETURN jsonb_build_object('workflow_execution', shop.wf_document(entry));
END $$;

CREATE FUNCTION shop.api_wf_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.wf_detail($1, $3, '', $6)
$$;

CREATE FUNCTION shop.api_wf_pair(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.wf_detail($1, $3, $4, $6)
$$;

CREATE FUNCTION shop.wf_replay_events(t text, flow text, tx text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    cursor_text text := coalesce(current_setting('shop.last_event_id', true), '0');
    cursor_id bigint;
    frames text;
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb OR cursor_text !~ '^[0-9]{1,18}$' THEN
        PERFORM shop.reject(400);
    END IF;
    cursor_id := cursor_text::bigint;

    -- The outer join distinguishes an empty replay from a missing execution.
    SELECT coalesce(string_agg('id: ' || event.seq || E'\nevent: ' || (event.doc->>'event_type')
             || E'\ndata: ' || event.doc::text || E'\n\n', '' ORDER BY event.seq), E': ready\n\n')
    INTO frames
    FROM public.workflow_execution e
    LEFT JOIN LATERAL (
        SELECT item AS doc, (item->>'seq')::bigint AS seq
        FROM jsonb_array_elements(e.execution->'events') AS items(item)
    ) event ON event.seq > cursor_id
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t
      AND e.workflow_id = 'order-review' AND e.workflow_id = flow
      AND (tx = '' OR e.transaction_id = tx)
    HAVING count(*) > 0;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    RETURN to_jsonb(frames);
END $$;

CREATE FUNCTION shop.api_wf_feed(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.wf_replay_events($1, $3, '', $6)
$$;

CREATE FUNCTION shop.api_wf_pair_feed(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.wf_replay_events($1, $3, $4, $6)
$$;

GRANT SELECT ON public.workflow_execution TO shop;
