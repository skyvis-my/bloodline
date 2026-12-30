-- P19 lane: Workflow execution READ enhancements for Medusa parity.
-- Adds q text search over transaction_id and status enum filtering to the list endpoint.
-- All identifiers prefixed with p19_ to avoid collision with other lanes.

-- Validate status parameter against the intersection of Medusa's enum and native implementation states.
-- Native uses: waiting, succeeded, failed, compensated, cancelled
-- Medusa adds: pending, running, compensating (not yet implemented in native)
CREATE FUNCTION shop.p19_wf_valid_status(status text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT status IN ('pending', 'running', 'waiting', 'compensating', 'succeeded', 'compensated', 'cancelled', 'failed');
$$;

-- List workflow executions with optional q (text search on transaction_id) and status filters.
-- Matches Medusa's AdminGetWorkflowExecutionsParams validator.
CREATE FUNCTION shop.p19_wf_list_filtered(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    q_param text := body->>'q';
    status_param text := body->>'status';
    tx_param text := body->>'transaction_id';
    wf_param text := body->>'workflow_id';
    parent_run_param text := body->>'parent_run_id';
    limit_val integer := 100;
    offset_val integer := 0;
    result jsonb;
BEGIN
    -- Validate body contains only allowed query parameters.
    IF body - ARRAY['q', 'status', 'transaction_id', 'workflow_id', 'parent_run_id',
                     'state', 'created_at', 'limit', 'offset', 'fields', 'order'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate q parameter if present.
    IF q_param IS NOT NULL AND (jsonb_typeof(body->'q') <> 'string' OR octet_length(q_param) > 256) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate status parameter if present.
    IF status_param IS NOT NULL AND NOT shop.p19_wf_valid_status(status_param) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate transaction_id format if present.
    IF tx_param IS NOT NULL AND (jsonb_typeof(body->'transaction_id') <> 'string'
        OR tx_param !~ '^[A-Za-z0-9_-]{1,100}$') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Extract pagination parameters.
    IF body ? 'limit' THEN
        IF jsonb_typeof(body->'limit') <> 'number' OR (body->>'limit') !~ '^[0-9]{1,3}$' THEN
            PERFORM shop.reject(400);
        END IF;
        limit_val := (body->>'limit')::integer;
        IF limit_val > 100 THEN PERFORM shop.reject(400); END IF;
    END IF;

    IF body ? 'offset' THEN
        IF jsonb_typeof(body->'offset') <> 'number' OR (body->>'offset') !~ '^[0-9]{1,7}$' THEN
            PERFORM shop.reject(400);
        END IF;
        offset_val := (body->>'offset')::integer;
        IF offset_val > 1000000 THEN PERFORM shop.reject(400); END IF;
    END IF;

    -- Build the filtered query.
    -- Note: Native implementation stores workflow state in the 'state' column, not a separate 'status' column.
    -- Medusa's status enum maps to native states as follows:
    --   pending/running -> not yet used in native (would need additional lifecycle tracking)
    --   waiting -> state = 'waiting'
    --   compensating -> not yet used in native (intermediate state during compensation)
    --   succeeded -> state = 'succeeded'
    --   compensated -> state = 'compensated'
    --   cancelled -> state = 'cancelled'
    --   failed -> state = 'failed'
    RETURN (
        WITH matches AS NOT MATERIALIZED (
            SELECT e.id, e.workflow_id, e.transaction_id, e.state,
                   e.execution->'version' AS version, e.created_at, e.updated_at,
                   e.finished_at, e.execution->>'last_error' AS last_error,
                   e.execution->>'end_state' AS end_state
            FROM public.workflow_execution e
            WHERE e.deleted_at IS NULL
              AND e.context->>'tenant' = t
              AND e.workflow_id = 'order-review'
              AND (q_param IS NULL OR position(lower(q_param) IN lower(e.transaction_id)) > 0)
              AND (status_param IS NULL OR e.state = status_param)
              AND (tx_param IS NULL OR e.transaction_id = tx_param)
              AND (wf_param IS NULL OR e.workflow_id = wf_param)
              AND (parent_run_param IS NULL OR e.run_id = parent_run_param)
        ), page AS (
            SELECT * FROM matches ORDER BY created_at DESC, id LIMIT limit_val OFFSET offset_val
        )
        SELECT jsonb_build_object(
            'workflow_executions', coalesce(jsonb_agg(to_jsonb(page) ORDER BY created_at DESC, id), '[]'::jsonb),
            'count', (SELECT count(*) FROM matches),
            'limit', limit_val,
            'offset', offset_val)
        FROM page
    );
END $$;

-- Enhanced detail response that includes acknowledgement wrapper for cancel/retry operations.
-- Medusa returns { acknowledgement: { exists?, hasFailed, hasFinished } } for these mutations.
CREATE FUNCTION shop.p19_wf_acknowledgement(entry public.workflow_execution) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'exists', true,
        'hasFailed', entry.state IN ('failed', 'compensated'),
        'hasFinished', entry.state IN ('succeeded', 'failed', 'compensated', 'cancelled'));
$$;

-- Cancel response wrapper that adds the acknowledgement field.
CREATE FUNCTION shop.p19_wf_cancel_response(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    tx text := body->>'transaction_id';
    entry public.workflow_execution;
    result jsonb;
BEGIN
    IF tx IS NULL OR jsonb_typeof(body->'transaction_id') <> 'string'
       OR body - 'transaction_id' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Reuse the existing wf_action logic but wrap the response.
    result := shop.wf_action(t, who, rid, 'cancel', body);

    -- Extract the execution from the response to build acknowledgement.
    SELECT e.* INTO entry
    FROM public.workflow_execution e
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t
      AND e.workflow_id = 'order-review' AND e.transaction_id = tx
    ORDER BY e.created_at DESC, e.id LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('acknowledgement', jsonb_build_object('exists', false));
    END IF;

    RETURN jsonb_build_object('acknowledgement', shop.p19_wf_acknowledgement(entry));
END $$;

-- Retry compensation response wrapper with acknowledgement.
CREATE FUNCTION shop.p19_wf_retry_response(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    tx text := body->>'transaction_id';
    entry public.workflow_execution;
    result jsonb;
BEGIN
    IF tx IS NULL OR jsonb_typeof(body->'transaction_id') <> 'string'
       OR body - 'transaction_id' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Reuse the existing wf_action logic but wrap the response.
    result := shop.wf_action(t, who, rid, 'retry', body);

    -- Extract the execution from the response to build acknowledgement.
    SELECT e.* INTO entry
    FROM public.workflow_execution e
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t
      AND e.workflow_id = 'order-review' AND e.transaction_id = tx
    ORDER BY e.created_at DESC, e.id LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('acknowledgement', jsonb_build_object('exists', false));
    END IF;

    RETURN jsonb_build_object('acknowledgement', shop.p19_wf_acknowledgement(entry));
END $$;

-- API entry points for the enhanced list with q and status filters.
CREATE FUNCTION shop.api_p19_wf_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.p19_wf_list_filtered($1, $2, $3, $4, $5, $6);
$$;

-- API entry point for cancel with acknowledgement wrapper.
CREATE FUNCTION shop.api_p19_wf_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.p19_wf_cancel_response($1, $2, $3, $4, $5, $6);
$$;

-- API entry point for retry with acknowledgement wrapper.
CREATE FUNCTION shop.api_p19_wf_retry(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.p19_wf_retry_response($1, $2, $3, $4, $5, $6);
$$;

REVOKE EXECUTE ON FUNCTION shop.p19_wf_valid_status(text),
    shop.p19_wf_list_filtered(text,text,text,text,text,jsonb),
    shop.p19_wf_acknowledgement(public.workflow_execution),
    shop.p19_wf_cancel_response(text,text,text,text,text,jsonb),
    shop.p19_wf_retry_response(text,text,text,text,text,jsonb),
    shop.api_p19_wf_list(text,text,text,text,text,jsonb),
    shop.api_p19_wf_cancel(text,text,text,text,text,jsonb),
    shop.api_p19_wf_retry(text,text,text,text,text,jsonb) FROM PUBLIC;
