-- Lane p19_workflow / admin: async step answers, engine permission keys and the
-- cloud announcement surface. Everything here delegates to state the framework
-- already owns: public.workflow_execution, public.rbac_permission and the one
-- tenant preference store that native/checks/storage.sql pins.

-- Medusa's step mutations carry {transaction_id, step_id} and answer {success:true}.
-- An async step that answers leaves the run invoked, so the engine's own terminal
-- action is not the right owner for it; the lane records the step result instead and
-- leaves the run waiting. Replaying the same answer changes nothing, which is what
-- makes the step safe to retry after a lost response.
CREATE FUNCTION shop.lwfa_wf_step(t text, who text, flow text, kind text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.workflow_execution;
    stored jsonb;
    steps jsonb;
    slot integer;
    status text;
    settled text;
    events jsonb;
BEGIN
    IF flow IS DISTINCT FROM 'order-review' THEN PERFORM shop.reject(404); END IF;
    IF kind NOT IN ('success', 'failure') THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['transaction_id', 'step_id'] <> '{}'::jsonb
       OR jsonb_typeof(body->'transaction_id') <> 'string'
       OR body->>'transaction_id' !~ '^[A-Za-z0-9_-]{1,100}$'
       OR jsonb_typeof(body->'step_id') <> 'string'
       OR octet_length(body->>'step_id') = 0 OR octet_length(body->>'step_id') > 128 THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT e.* INTO entry FROM public.workflow_execution e
    WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = flow
      AND e.transaction_id = body->>'transaction_id'
    ORDER BY e.created_at DESC, e.id LIMIT 1 FOR UPDATE OF e;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF entry.state <> 'waiting' THEN PERFORM shop.reject(409); END IF;

    stored := entry.execution->'steps';
    SELECT ordinality - 1, step->>'status' INTO slot, status
    FROM jsonb_array_elements(stored) WITH ORDINALITY AS listed(step, ordinality)
    WHERE step->>'step_id' = body->>'step_id'
    LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    settled := CASE WHEN kind = 'success' THEN 'done' ELSE 'failed' END;
    -- A replayed answer for a step that already settled is the same effect, not a new one:
    -- no second event and no second version, so the caller cannot tell a retry from the first.
    IF status = settled THEN RETURN jsonb_build_object('success', true); END IF;
    IF status <> 'waiting' THEN PERFORM shop.reject(409); END IF;

    steps := jsonb_set(stored, '{' || slot || '}', stored->slot || jsonb_build_object(
        'status', settled,
        'error', CASE WHEN kind = 'failure' THEN 'step failed' END,
        'invoke_attempts', coalesce((stored->slot #>> '{invoke_attempts}')::bigint, 1) + 1,
        'updated_at', now()));
    events := entry.execution->'events' || shop.wf_event(entry.id,
        CASE WHEN kind = 'success' THEN 'step_completed' ELSE 'step_failed' END,
        body->>'step_id', NULL);

    -- The run stays waiting: an async step has answered but the transaction has not
    -- resolved, and only the completion mutation may settle it.
    UPDATE public.workflow_execution e
    SET execution = entry.execution || jsonb_build_object(
            'version', coalesce((entry.execution->>'version')::bigint, 1) + 1,
            'steps', steps, 'events', events),
        updated_at = now()
    WHERE e.id = entry.id;

    RETURN jsonb_build_object('success', true);
END $$;

CREATE FUNCTION shop.api_lwfa_step_success(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_wf_step($1, $2, $3, 'success', $6)
$$;

CREATE FUNCTION shop.api_lwfa_step_failure(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_wf_step($1, $2, $3, 'failure', $6)
$$;

-- Engine permission keys, resolved from the role catalog the identity lane seeds.
-- A seat encodes its scope inside the join key, so the trailing handle is the role.
-- Ordinary keys widen: `resource:*` or `*:action` covers them. The run mutation does not
-- widen at all and asks for the catalogue's *:* holder, which is how a wildcard seat such
-- as `*:read` is refused a run while the super seat passes.
CREATE FUNCTION shop.lwfa_allowed(who text, resource text, action text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN action = 'run' THEN EXISTS (
        SELECT 1 FROM public.user_rbac_role seat
        JOIN public.rbac_role role ON role.id =
            split_part(seat.rbac_role_id, ':', array_length(string_to_array(seat.rbac_role_id, ':'), 1))
            AND role.deleted_at IS NULL
        JOIN public.rbac_permission p ON p.role_id = role.id
        WHERE seat.user_id = who AND seat.deleted_at IS NULL
          AND p.resource = '*' AND p.action = '*'
    ) ELSE EXISTS (
        SELECT 1 FROM public.user_rbac_role seat
        JOIN public.rbac_role role ON role.id =
            split_part(seat.rbac_role_id, ':', array_length(string_to_array(seat.rbac_role_id, ':'), 1))
            AND role.deleted_at IS NULL
        JOIN public.rbac_permission p ON p.role_id = role.id
        WHERE seat.user_id = who AND seat.deleted_at IS NULL
          AND p.resource IN (resource, '*') AND p.action IN (action, '*')
    ) END
$$;

CREATE FUNCTION shop.lwfa_enforce(who text, resource text, action text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF coalesce(who, '') = '' THEN PERFORM shop.reject(403); END IF;
    IF NOT shop.lwfa_allowed(who, resource, action) THEN PERFORM shop.reject(403); END IF;
END $$;

-- The run route is the only engine mutation a scoped wildcard may not reach.
CREATE FUNCTION shop.api_lwfa_wf_run(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.lwfa_enforce(who, 'workflow_execution', 'run');
    RETURN shop.wf_action(t, who, rid, 'run', body);
END $$;

-- Same deferral as 50_wfquery.sql: shop.wf_detail is created by native/admin/ops/50_wfread.sql:22,
-- which the install glob runs after this directory.
SET check_function_bodies = off;
CREATE FUNCTION shop.api_lwfa_wf_pair(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.wf_detail($1, $3, $4, $6)
$$;
RESET check_function_bodies;

-- Cloud announcements and preferences. The preference rows, their all-enabled defaults
-- and the tenant scoping rule belong to the p19 store, which native/checks/storage.sql
-- pins as the single source; this lane only owns the routes. Announcements stay empty,
-- which is the answer the native example gives when the cloud API is unreachable.
CREATE FUNCTION shop.lwfa_announcements(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    flags jsonb;
    kinds text[];
BEGIN
    PERFORM shop.lwfa_enforce(who, 'cloud_announcement', 'read');
    IF body - ARRAY['type', 'limit', 'offset', 'order', 'fields'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    flags := coalesce(shop.p19_cloud_preferences_get(t)->'announcement_preferences',
        '{"security":true,"feature":true,"cloud":true}'::jsonb);
    kinds := CASE WHEN body ? 'type' AND jsonb_typeof(body->'type') = 'string'
        THEN string_to_array(replace(lower(body->>'type'), ' ', ''), ',')
        WHEN NOT body ? 'type' THEN ARRAY['security', 'feature', 'cloud']
        ELSE NULL END;
    IF kinds IS NULL OR cardinality(kinds) = 0 OR NOT kinds <@ ARRAY['security', 'feature', 'cloud'] THEN
        PERFORM shop.reject(400);
    END IF;
    -- A disabled category is not requested at all, so asking only for disabled types is a
    -- refusal rather than an empty answer.
    IF NOT EXISTS (SELECT FROM unnest(kinds) kind WHERE coalesce((flags->>kind)::boolean, false)) THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN jsonb_build_object('announcements', '[]'::jsonb);
END $$;

-- One arm serves both spellings of the step mutation. The review completion carries a
-- response member and belongs to the engine, which owns the terminal transition; a bare
-- {transaction_id, step_id} is the Admin step answer, which leaves the run open. Anything
-- else is refused rather than guessed at, so no existing caller changes behaviour.
CREATE FUNCTION shop.api_lwfa_step_answer(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'response' OR NOT body ? 'step_id' THEN
        RETURN shop.wf_action(t, who, rid, 'success', body);
    END IF;
    IF body - ARRAY['transaction_id', 'step_id'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.lwfa_wf_step(t, who, rid, 'success', body);
END $$;

CREATE FUNCTION shop.api_lwfa_step(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF NOT body ? 'step_id' THEN
        RETURN shop.wf_action(t, who, rid, 'failure', body);
    END IF;
    IF body - ARRAY['transaction_id', 'step_id'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.lwfa_wf_step(t, who, rid, 'failure', body);
END $$;

CREATE FUNCTION shop.api_lwfa_announcements(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.lwfa_announcements($1, $2, $3, $4, $5, $6)
$$;

CREATE FUNCTION shop.api_lwfa_preferences_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.lwfa_enforce(who, 'cloud_announcement', 'read');
    RETURN shop.p19_cloud_preferences_get(t);
END $$;

CREATE FUNCTION shop.api_lwfa_preferences_post(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.lwfa_enforce(who, 'cloud_announcement', 'update');
    RETURN shop.p19_cloud_preferences_update(t, who, body);
END $$;
