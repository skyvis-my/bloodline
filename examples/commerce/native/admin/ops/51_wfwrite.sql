CREATE SEQUENCE shop.workflow_event_seq AS bigint;
GRANT USAGE ON SEQUENCE shop.workflow_event_seq TO shop;
GRANT SELECT ON public.workflow_execution TO shop;
GRANT INSERT (id, workflow_id, transaction_id, run_id, state, execution, context),
    UPDATE (state, execution, updated_at) ON public.workflow_execution TO shop;

CREATE FUNCTION shop.wf_document(entry public.workflow_execution) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(entry.execution, '{}'::jsonb) - ARRAY['events', 'review']
        || jsonb_build_object(
            'id', entry.id, 'workflow_id', entry.workflow_id,
            'transaction_id', entry.transaction_id, 'state', entry.state,
            'created_at', entry.created_at, 'updated_at', entry.updated_at,
            'context', entry.context - 'tenant');
$$;

CREATE FUNCTION shop.wf_event(eid text, kind text, step text, payload jsonb) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('seq', nextval('shop.workflow_event_seq'), 'execution_id', eid,
        'event_type', kind, 'step_id', step, 'payload', payload, 'created_at', now());
$$;

CREATE FUNCTION shop.wf_response(entry public.workflow_execution, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('workflow_execution', CASE WHEN fields IS NULL
        THEN shop.wf_document(entry) ELSE (
            SELECT jsonb_object_agg(key, value)
            FROM jsonb_each(shop.wf_document(entry))
            WHERE key = ANY(fields)
        ) END);
$$;

CREATE FUNCTION shop.wf_step(eid text, ordinal integer, name text, awaits boolean,
    status text, output jsonb, compensation text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('execution_id', eid, 'ordinal', ordinal, 'step_id', name,
        'awaits', awaits, 'status', status, 'output', output, 'error', NULL,
        'compensation', compensation, 'compensation_error', NULL,
        'invoke_attempts', 1, 'compensate_attempts', 0, 'updated_at', now());
$$;

CREATE FUNCTION shop.wf_action(t text, who text, flow text, action text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    tx text := body->>'transaction_id';
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    fields text[];
    oid text;
    eid text;
    current_run public.workflow_execution;
    snapshot jsonb;
    events jsonb;
    steps jsonb;
    answer jsonb := body->'response';
    basis text;
    result text;
    reverting boolean;
BEGIN
    IF flow IS DISTINCT FROM 'order-review' THEN PERFORM shop.reject(404); END IF;
    IF t IS NULL OR t = '' OR who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF query <> '{}' THEN
        fields := string_to_array(replace(query->>'fields', '*steps', 'steps'), ',');
        IF query - 'fields' <> '{}' OR jsonb_typeof(query->'fields') IS DISTINCT FROM 'string'
           OR octet_length(query->>'fields') > 256 OR cardinality(fields) = 0
           OR NOT fields <@ ARRAY['id', 'workflow_id', 'transaction_id', 'state', 'created_at',
               'updated_at', 'context', 'order_id', 'input', 'output', 'version', 'finished_at',
               'last_error', 'end_state', 'steps'] THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR
       (body ? 'transaction_id' AND (jsonb_typeof(body->'transaction_id') <> 'string'
         OR tx !~ '^[A-Za-z0-9_-]{1,100}$')) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Scope the serialization to the tenant's feed so a later committed event cannot
    -- advance a subscriber past an event from an earlier writer still in flight.
    PERFORM pg_advisory_xact_lock(hashtextextended('shop.workflow:' || t || ':' || flow, 0));
    IF action = 'run' THEN
        oid := body->'input'->>'order_id';
        IF jsonb_typeof(body->'input'->'order_id') IS DISTINCT FROM 'string'
           OR btrim(oid) = '' OR body - ARRAY['transaction_id', 'input'] <> '{}' THEN
            PERFORM shop.reject(400);
        END IF;
        tx := coalesce(tx, gen_random_uuid()::text);
    ELSE
        IF tx IS NULL THEN PERFORM shop.reject(400); END IF;
        SELECT w.* INTO current_run FROM public.workflow_execution w
        WHERE w.context->>'tenant' = t AND w.workflow_id = flow AND w.transaction_id = tx
          AND w.deleted_at IS NULL
        ORDER BY w.created_at DESC, w.id LIMIT 1 FOR UPDATE OF w;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        eid := current_run.id;
        oid := current_run.execution->>'order_id';
    END IF;

    PERFORM FROM public."order" o WHERE o.id = oid AND o.metadata->>'tenant' = t
        AND o.deleted_at IS NULL AND NOT o.is_draft_order FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF action = 'run' THEN
        IF EXISTS (
            SELECT FROM public.workflow_execution w
            WHERE w.context->>'tenant' = t AND w.workflow_id = flow AND w.deleted_at IS NULL
              AND (w.transaction_id = tx OR (w.execution->>'order_id' = oid
                   AND w.execution #>> '{review,stage}' = 'open'))
        ) THEN
            PERFORM shop.reject(409);
        END IF;
        SELECT w.id INTO basis FROM public.workflow_execution w
        WHERE w.context->>'tenant' = t AND w.workflow_id = flow AND w.deleted_at IS NULL
          AND w.execution->>'order_id' = oid AND w.execution #>> '{review,stage}' = 'decided'
        ORDER BY w.updated_at DESC, w.id LIMIT 1;

        eid := shop.uid('wf_');
        steps := jsonb_build_array(
            shop.wf_step(eid, 1, 'reserve', false, 'done', jsonb_build_object('order_id', oid), 'pending'),
            shop.wf_step(eid, 2, 'review', true, 'waiting', NULL, 'none'));
        events := jsonb_build_array(shop.wf_event(eid, 'run_started', NULL, NULL));
        events := events || shop.wf_event(eid, 'step_completed', 'reserve', NULL);
        events := events || shop.wf_event(eid, 'step_waiting', 'review', NULL);
        snapshot := jsonb_build_object('order_id', oid, 'input', body->'input', 'output', NULL,
            'version', 1, 'finished_at', NULL, 'last_error', NULL, 'end_state', NULL,
            'review', jsonb_build_object('stage', 'open', 'based_on', basis),
            'steps', steps, 'events', events);

        INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, run_id, state, execution, context)
        VALUES (eid, flow, tx, eid, 'waiting', snapshot, jsonb_build_object('tenant', t, 'actor', who))
        RETURNING * INTO current_run;
        RETURN shop.wf_response(current_run, fields);
    END IF;

    snapshot := current_run.execution;
    steps := snapshot->'steps';
    events := snapshot->'events';
    IF action IN ('success', 'failure') THEN
        IF current_run.state <> 'waiting' THEN PERFORM shop.reject(409); END IF;
        IF body->>'step_id' IS DISTINCT FROM 'review' OR
           (action = 'success' AND coalesce(answer->>'decision', '') NOT IN ('approved', 'rejected')) THEN
            PERFORM shop.reject(400);
        END IF;
        IF action = 'success' THEN
            steps := jsonb_set(steps, '{1}', steps->1 || jsonb_build_object(
                'status', 'done', 'output', answer, 'updated_at', now()));
            events := events || shop.wf_event(eid, 'step_completed', 'review', answer);

            UPDATE public.workflow_execution w SET execution = w.execution - 'review'
            WHERE w.context->>'tenant' = t AND w.workflow_id = flow AND w.deleted_at IS NULL
              AND w.execution->>'order_id' = oid AND w.execution #>> '{review,stage}' = 'decided';
            snapshot := jsonb_set(snapshot, '{review}', snapshot->'review' || jsonb_build_object(
                'stage', 'decided', 'decision', answer->>'decision', 'decided_at', now()));
        ELSE
            steps := jsonb_set(steps, '{1}', steps->1 || jsonb_build_object(
                'status', 'failed', 'error', 'review failed', 'updated_at', now()));
            events := events || shop.wf_event(eid, 'step_failed', 'review', answer);
        END IF;
    ELSIF body - 'transaction_id' <> '{}' OR action NOT IN ('cancel', 'retry') THEN
        PERFORM shop.reject(400);
    ELSIF (action = 'cancel' AND current_run.state NOT IN ('waiting', 'succeeded'))
       OR (action = 'retry' AND current_run.state <> 'failed') THEN
        PERFORM shop.reject(409);
    END IF;

    IF action = 'success' THEN
        result := 'succeeded';
    ELSE
        reverting := EXISTS (
            SELECT FROM public.workflow_execution w
            WHERE w.context->>'tenant' = t AND w.workflow_id = flow AND w.deleted_at IS NULL
              AND w.execution->>'order_id' = oid AND w.execution #>> '{review,stage}' = 'open'
              AND w.execution #>> '{review,based_on}' = eid
        );
        result := CASE WHEN reverting THEN 'failed'
            WHEN action = 'failure' THEN 'compensated'
            WHEN action = 'retry' THEN snapshot->>'end_state'
            ELSE 'cancelled' END;

        IF NOT reverting THEN snapshot := snapshot - 'review'; END IF;
        steps := jsonb_set(steps, '{0}', steps->0 || jsonb_build_object(
            'compensation', CASE WHEN reverting THEN 'failed' ELSE 'done' END,
            'compensation_error', CASE WHEN reverting THEN 'dependent review is open' END,
            'compensate_attempts', (steps #>> '{0,compensate_attempts}')::integer + 1,
            'updated_at', now()));
        events := events || shop.wf_event(eid, 'compensation_started', 'reserve', NULL);
        events := events || shop.wf_event(eid,
            CASE WHEN reverting THEN 'compensation_failed' ELSE 'compensation_completed' END,
            'reserve', NULL);
    END IF;
    events := events || shop.wf_event(eid, 'run_finished', NULL,
        jsonb_build_object('state', result, 'actor', who));

    UPDATE public.workflow_execution w
    SET state = result, updated_at = now(), execution = snapshot || jsonb_build_object(
        'version', (snapshot->>'version')::bigint + 1, 'finished_at', now(),
        'output', CASE WHEN result = 'succeeded' THEN answer END,
        'end_state', CASE WHEN result = 'failed' THEN
            CASE WHEN action = 'failure' THEN 'compensated'
                 WHEN action = 'retry' THEN snapshot->>'end_state' ELSE 'cancelled' END END,
        'last_error', CASE WHEN result = 'failed' THEN 'dependent review is open' END,
        'steps', steps, 'events', events)
    WHERE w.context->>'tenant' = t AND w.workflow_id = flow AND w.transaction_id = tx
      AND w.run_id = current_run.run_id AND w.deleted_at IS NULL
    RETURNING w.* INTO current_run;
    RETURN shop.wf_response(current_run, fields);
END;
$$;

CREATE FUNCTION shop.api_wf_run(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.wf_action(t, who, rid, 'run', body);
$$;

CREATE FUNCTION shop.api_wf_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.wf_action(t, who, rid, 'cancel', body);
$$;

CREATE FUNCTION shop.api_wf_retry(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.wf_action(t, who, rid, 'retry', body);
$$;

CREATE FUNCTION shop.api_wf_success(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.wf_action(t, who, rid, 'success', body);
$$;

CREATE FUNCTION shop.api_wf_failure(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.wf_action(t, who, rid, 'failure', body);
$$;
