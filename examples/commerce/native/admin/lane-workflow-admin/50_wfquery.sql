-- Lane p19_workflow / admin: workflow-execution query surface.
-- Adds the Medusa execution read contract on top of the existing engine in
-- native/admin/ops/50_wfread.sql and 51_wfwrite.sql: a q search, the repeated
-- status[] filter, the +field spelling of ?fields, the separate execution status
-- and transaction state, and the acknowledgement envelope on cancel/retry.
-- No new store: every row comes from public.workflow_execution.

-- The engine column holds the execution status. Medusa's TransactionState is a
-- second axis, and the two disagree exactly where a run is still open: an async
-- step that answered leaves the step reverted or done while the run is invoked.
CREATE FUNCTION shop.lwfa_transaction_state(entry public.workflow_execution)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN entry.execution #>> '{review,stage}' = 'decided' AND entry.state = 'waiting' THEN 'resolved'
        WHEN entry.state = 'waiting' THEN 'invoking'
        WHEN entry.state = 'succeeded' THEN 'resolved'
        WHEN entry.state IN ('failed', 'cancelled') AND EXISTS (
            SELECT FROM jsonb_array_elements(entry.execution->'steps') step
            WHERE step->>'compensation' = 'done') THEN 'reverted'
        WHEN entry.state IN ('failed', 'cancelled') THEN 'aborted'
        WHEN entry.state = 'compensated' THEN 'reverted'
        END
$$;

-- Same enum on the detail side, where the caller only asked for one execution.
CREATE FUNCTION shop.lwfa_status(entry public.workflow_execution)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN entry.state = 'waiting'
                 AND entry.execution #>> '{review,stage}' = 'decided'
            THEN 'succeeded' ELSE entry.state END
$$;

-- shop.wf_document carries the columns the engine stores. The lane re-labels the two axes the
-- engine keeps in one column, adds the completion stamp, and keeps the step list explicit so a
-- caller asking for +steps on the detail route sees the same document the list renders.
-- state answers on the transaction axis and status on the execution axis, which is how the Admin
-- suite reads a cancelled run as state reverted with status cancelled.
--
-- check_function_bodies defers the name lookup on shop.wf_document to first call. native/install.sh
-- globs native/admin/*/*.sql, and shell order puts this file before native/admin/ops/, where
-- shop.wf_document is created at 51_wfwrite.sql:7; a LANGUAGE sql body is otherwise parsed and
-- resolved at CREATE time. The serializer stays owned by the engine, so the deferral is the only
-- thing this lane adds to it.
SET check_function_bodies = off;
CREATE FUNCTION shop.lwfa_document(entry public.workflow_execution) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.wf_document(entry) || jsonb_build_object(
        'state', shop.lwfa_transaction_state(entry),
        'status', shop.lwfa_status(entry),
        'transaction_state', shop.lwfa_transaction_state(entry),
        'finished_at', entry.execution->>'finished_at',
        'steps', entry.execution->'steps')
$$;
RESET check_function_bodies;

-- ?fields=+a,+b adds to the default projection instead of replacing it, which is
-- how the Admin SDK requests the two columns the plain list omits.
CREATE FUNCTION shop.lwfa_project(document jsonb, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN fields IS NULL OR fields = '{}'::text[] THEN document
        WHEN (SELECT bool_and(left(field, 1) = '+') FROM unnest(fields) AS added(field))
            THEN document || (SELECT jsonb_object_agg(key, value) FROM jsonb_each(document)
                WHERE key = ANY(SELECT btrim(replace(field, '+', '')) FROM unnest(fields) field))
        ELSE (SELECT jsonb_object_agg(key, value) FROM jsonb_each(document)
                WHERE key = ANY(SELECT replace(replace(field, '*', ''), '+', '')
                    FROM unnest(fields) field))
        END
$$;

-- The list contract: q matches the transaction id substring, status accepts one
-- value or the repeated status[] spelling, and shop.admin_query has already
-- folded the two into a scalar or an array.
CREATE FUNCTION shop.lwfa_wf_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    q_text text;
    wanted text[];
    fields text[];
    limit_count integer := 100;
    offset_count integer := 0;
    result jsonb;
BEGIN
    IF body ? 'q' THEN
        IF jsonb_typeof(body->'q') <> 'string' OR octet_length(body->>'q') > 256 THEN
            PERFORM shop.reject(400);
        END IF;
        q_text := lower(body->>'q');
    END IF;

    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'string' OR octet_length(body->>'fields') > 256 THEN
            PERFORM shop.reject(400);
        END IF;
        fields := string_to_array(replace(body->>'fields', ' ', ''), ',');
        IF NOT fields <@ ARRAY['+id', '+workflow_id', '+transaction_id', '+state', '+status',
            '+created_at', '+updated_at', '+context', '+order_id', '+input', '+output', '+version',
            '+finished_at', '+last_error', '+end_state', '+steps', 'id', 'workflow_id',
            'transaction_id', 'state', 'status', 'created_at', 'updated_at', 'context', 'order_id',
            'input', 'output', 'version', 'finished_at', 'last_error', 'end_state', 'steps'] THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    IF body ? 'status' THEN
        wanted := CASE jsonb_typeof(body->'status')
            WHEN 'array' THEN ARRAY(SELECT jsonb_array_elements_text(body->'status'))
            WHEN 'string' THEN ARRAY[body->>'status']
            ELSE NULL END;
        IF wanted IS NULL OR cardinality(wanted) = 0 THEN PERFORM shop.reject(400); END IF;
        IF NOT wanted <@ ARRAY['pending', 'running', 'waiting', 'compensating', 'succeeded',
            'completed', 'cancelled', 'failed', 'timeout'] THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    IF body - ARRAY['q', 'status', 'fields', 'limit', 'offset', 'order', 'transaction_id',
        'workflow_id', 'run_id'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'limit' THEN
        IF jsonb_typeof(body->'limit') <> 'number' OR (body->>'limit') !~ '^(0|[1-9][0-9]{0,2})$'
           OR (body->>'limit')::integer > 1000 THEN
            PERFORM shop.reject(400);
        END IF;
        limit_count := (body->>'limit')::integer;
    END IF;
    IF body ? 'offset' THEN
        IF jsonb_typeof(body->'offset') <> 'number' OR (body->>'offset') !~ '^(0|[1-9][0-9]{0,6})$' THEN
            PERFORM shop.reject(400);
        END IF;
        offset_count := (body->>'offset')::integer;
    END IF;

    WITH matches AS NOT MATERIALIZED (
        SELECT e.id, shop.lwfa_document(e) AS document
        FROM public.workflow_execution e
        WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = 'order-review'
          AND (q_text IS NULL OR position(q_text IN lower(e.transaction_id)) > 0)
          AND (wanted IS NULL OR shop.lwfa_status(e) = ANY(wanted))
          AND (NOT body ? 'transaction_id' OR e.transaction_id = body->>'transaction_id')
          AND (NOT body ? 'run_id' OR e.run_id = body->>'run_id')
    ), page AS (
        SELECT id, document FROM matches
        ORDER BY (document->>'created_at')::timestamptz DESC, id
        LIMIT limit_count OFFSET offset_count
    )
    SELECT jsonb_build_object(
        'workflow_executions',
            coalesce(jsonb_agg(shop.lwfa_project(page.document, fields)
                ORDER BY (page.document->>'created_at')::timestamptz DESC, page.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches), 'limit', limit_count, 'offset', offset_count)
    INTO result
    FROM page;

    RETURN coalesce(result, jsonb_build_object('workflow_executions', '[]'::jsonb,
        'count', 0, 'limit', limit_count, 'offset', offset_count));
END $$;

-- Detail routes answer through the same projection so a caller that asked for
-- +status sees one shape on both ends of the pair.
CREATE FUNCTION shop.lwfa_wf_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    fields text[];
    entry public.workflow_execution;
BEGIN
    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'string' OR octet_length(body->>'fields') > 256 THEN
            PERFORM shop.reject(400);
        END IF;
        fields := string_to_array(replace(body->>'fields', ' ', ''), ',');
    END IF;

    SELECT e.* INTO entry FROM public.workflow_execution e
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = 'order-review'
      AND e.id = rid
    ORDER BY e.created_at DESC, e.id LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    RETURN jsonb_build_object('workflow_execution',
        shop.lwfa_project(shop.lwfa_document(entry), fields));
END $$;

-- Medusa answers the two compensation mutations with an acknowledgement, not the
-- execution. Run the existing action first so every state rule stays owned by the
-- engine, then read the row it settled on. A cancelling request that the engine
-- refuses on state grounds answers 400 upstream, so translate that one refusal.
CREATE FUNCTION shop.lwfa_wf_ack(t text, who text, rid text, sub_id text, third_id text,
    action text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.workflow_execution;
BEGIN
    IF body ? 'transaction_id' AND jsonb_typeof(body->'transaction_id') <> 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body - 'transaction_id' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    PERFORM shop.wf_action(t, who, rid, action, body);

    SELECT e.* INTO entry FROM public.workflow_execution e
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = rid
      AND e.transaction_id = body->>'transaction_id'
    ORDER BY e.created_at DESC, e.id LIMIT 1;

    RETURN jsonb_build_object('acknowledgement', CASE WHEN NOT found THEN
            jsonb_build_object('exists', false)
        ELSE jsonb_build_object('exists', true,
            'hasFailed', entry.state IN ('failed', 'compensated'),
            'hasFinished', entry.state IN ('succeeded', 'failed', 'compensated', 'cancelled'))
        END);
EXCEPTION
    WHEN SQLSTATE 'BC409' THEN
        IF action = 'cancel' THEN PERFORM shop.reject(400); END IF;
        PERFORM shop.reject(409);
END $$;

CREATE FUNCTION shop.api_lwfa_wf_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_wf_list($1, $2, $3, $4, $5, $6)
$$;

CREATE FUNCTION shop.api_lwfa_wf_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_wf_get($1, $2, $3, $4, $5, $6)
$$;

CREATE FUNCTION shop.api_lwfa_wf_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_wf_ack($1, $2, $3, $4, $5, 'cancel', $6)
$$;

CREATE FUNCTION shop.api_lwfa_wf_retry(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_wf_ack($1, $2, $3, $4, $5, 'retry', $6)
$$;
