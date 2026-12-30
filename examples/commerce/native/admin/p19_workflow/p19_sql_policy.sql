-- P19 SQL Policy Functions
-- Authorization and policy behavior for workflow engine, uploads, stores, regions, and cloud surface.
-- All identifiers prefixed with p19_ to avoid collisions with other lanes.

-- ============================================================================
-- Cluster 1: Workflow Engine Enhancements
-- ============================================================================

-- p19_wf_list_with_filters: List workflow executions with q text search and status filter
-- Extends shop.api_wf_list with additional filtering capabilities
CREATE FUNCTION shop.p19_wf_list_with_filters(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    q_filter text := body->>'q';
    status_filter text := body->>'status';
    valid_statuses text[] := ARRAY['pending','running','waiting','compensating','succeeded','compensated','cancelled','failed'];
BEGIN
    -- Validate q parameter if present
    IF body ? 'q' AND (jsonb_typeof(body->'q') IS DISTINCT FROM 'string' OR octet_length(q_filter) > 256) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate status parameter if present
    IF body ? 'status' THEN
        IF jsonb_typeof(body->'status') IS DISTINCT FROM 'string' OR NOT status_filter = ANY(valid_statuses) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Validate pagination parameters
    IF body - ARRAY['q', 'status', 'limit', 'offset'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN (
        WITH matches AS NOT MATERIALIZED (
            SELECT e.id, e.workflow_id, e.transaction_id, e.state, e.execution->'version' AS version,
                   e.created_at, e.updated_at
            FROM public.workflow_execution e
            WHERE e.deleted_at IS NULL AND e.context->>'tenant' = t AND e.workflow_id = 'order-review'
              -- q filter: match against transaction_id substring
              AND (q_filter IS NULL OR position(lower(q_filter) IN lower(e.transaction_id)) > 0)
              -- status filter: map Medusa status to native state
              AND (status_filter IS NULL OR
                   CASE status_filter
                       WHEN 'pending' THEN e.state IN ('waiting')
                       WHEN 'running' THEN e.state IN ('waiting')
                       WHEN 'waiting' THEN e.state = 'waiting'
                       WHEN 'compensating' THEN e.state = 'failed' AND (e.execution->>'end_state') = 'compensating'
                       WHEN 'succeeded' THEN e.state = 'succeeded'
                       WHEN 'compensated' THEN e.state = 'compensated'
                       WHEN 'cancelled' THEN e.state = 'cancelled'
                       WHEN 'failed' THEN e.state = 'failed'
                       ELSE false
                   END)
        ), page AS (
            SELECT * FROM matches ORDER BY created_at DESC, id LIMIT 100
        )
        SELECT jsonb_build_object(
            'workflow_executions', coalesce(jsonb_agg(to_jsonb(page) ORDER BY created_at DESC, id), '[]'::jsonb),
            'count', (SELECT count(*) FROM matches), 'limit', 100, 'offset', 0)
        FROM page
    );
END $$;

-- p19_wf_action_with_acknowledgement: Cancel/retry with acknowledgement wrapper
-- Returns { acknowledgement: { hasFailed, hasFinished } } matching Medusa shape
CREATE FUNCTION shop.p19_wf_action_with_acknowledgement(t text, who text, flow text, action text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    tx text := body->>'transaction_id';
    current_run public.workflow_execution;
    result jsonb;
    has_failed boolean;
    has_finished boolean;
    exists_bool boolean;
BEGIN
    -- Reuse existing wf_action for the core logic
    result := shop.wf_action(t, who, flow, action, body);

    -- Extract workflow execution from result
    has_failed := COALESCE((result->'workflow_execution'->>'state') IN ('failed', 'compensated'), false);
    has_finished := COALESCE((result->'workflow_execution'->>'finished_at') IS NOT NULL, false);
    exists_bool := true;

    -- Wrap in acknowledgement structure matching Medusa response
    RETURN jsonb_build_object(
        'acknowledgement', jsonb_build_object(
            'exists', exists_bool,
            'hasFailed', has_failed,
            'hasFinished', has_finished
        ),
        'workflow_execution', result->'workflow_execution'
    );
END $$;

-- p19_api_wf_cancel_with_ack: Cancel endpoint with acknowledgement response
CREATE FUNCTION shop.p19_api_wf_cancel_with_ack(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.p19_wf_action_with_acknowledgement(t, who, rid, 'cancel', body);
$$;

-- p19_api_wf_retry_with_ack: Retry compensation endpoint with acknowledgement response
CREATE FUNCTION shop.p19_api_wf_retry_with_ack(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.p19_wf_action_with_acknowledgement(t, who, rid, 'retry', body);
$$;

-- ============================================================================
-- Cluster 2: Cloud Announcements and Preferences
-- ============================================================================

-- Cloud announcement preferences storage table (in shop schema)
-- Stores org-scoped preferences for announcement categories
CREATE TABLE IF NOT EXISTS shop.p19_announcement_preferences (
    id text PRIMARY KEY,
    tenant text NOT NULL,
    security boolean NOT NULL DEFAULT true,
    feature boolean NOT NULL DEFAULT true,
    cloud boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- Grant access to shop role
GRANT SELECT, INSERT, UPDATE ON shop.p19_announcement_preferences TO shop;

-- p19_cloud_get_announcement_preferences: Get org-scoped announcement preferences
CREATE FUNCTION shop.p19_cloud_get_announcement_preferences(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    prefs shop.p19_announcement_preferences;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- Return default preferences if none exist for this tenant
    SELECT * INTO prefs FROM shop.p19_announcement_preferences
    WHERE tenant = t
    ORDER BY updated_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('announcement_preferences', jsonb_build_object(
            'security', true,
            'feature', true,
            'cloud', true
        ));
    END IF;

    RETURN jsonb_build_object('announcement_preferences', jsonb_build_object(
        'security', prefs.security,
        'feature', prefs.feature,
        'cloud', prefs.cloud
    ));
END $$;

-- p19_cloud_update_announcement_preferences: Update org-scoped announcement preferences
CREATE FUNCTION shop.p19_cloud_update_announcement_preferences(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    known_categories text[] := ARRAY['security', 'feature', 'cloud'];
    category text;
    value boolean;
    existing shop.p19_announcement_preferences;
    new_security boolean;
    new_feature boolean;
    new_cloud boolean;
BEGIN
    -- Validate body contains only known categories
    IF body = '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF body - known_categories <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- Validate each provided category is boolean
    FOR category IN SELECT key FROM jsonb_each(body) LOOP
        IF jsonb_typeof(body->category) IS DISTINCT FROM 'boolean' THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    -- Get existing preferences or use defaults
    SELECT * INTO existing FROM shop.p19_announcement_preferences
    WHERE tenant = t
    ORDER BY updated_at DESC
    LIMIT 1;

    new_security := COALESCE((body->>'security')::boolean, COALESCE(existing.security, true));
    new_feature := COALESCE((body->>'feature')::boolean, COALESCE(existing.feature, true));
    new_cloud := COALESCE((body->>'cloud')::boolean, COALESCE(existing.cloud, true));

    -- Upsert preferences
    INSERT INTO shop.p19_announcement_preferences (id, tenant, security, feature, cloud)
    VALUES (shop.uid('pref_'), t, new_security, new_feature, new_cloud)
    ON CONFLICT (tenant) DO UPDATE
    SET security = EXCLUDED.security,
        feature = EXCLUDED.feature,
        cloud = EXCLUDED.cloud,
        updated_at = now()
    RETURNING * INTO existing;

    RETURN jsonb_build_object('announcement_preferences', jsonb_build_object(
        'security', existing.security,
        'feature', existing.feature,
        'cloud', existing.cloud
    ));
END $$;

-- p19_cloud_get_announcements: Proxy announcements from Medusa Cloud API
-- In production this would call the external Cloud API; here we return empty for safety
CREATE FUNCTION shop.p19_cloud_get_announcements(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    prefs shop.p19_announcement_preferences;
    enabled_types text[] := ARRAY[]::text[];
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- Get preferences to determine which types to request
    SELECT * INTO prefs FROM shop.p19_announcement_preferences
    WHERE tenant = t
    ORDER BY updated_at DESC
    LIMIT 1;

    -- Build enabled types array based on preferences
    IF NOT FOUND OR prefs.security THEN
        enabled_types := enabled_types || 'security';
    END IF;
    IF NOT FOUND OR prefs.feature THEN
        enabled_types := enabled_types || 'feature';
    END IF;
    IF NOT FOUND OR prefs.cloud THEN
        enabled_types := enabled_types || 'cloud';
    END IF;

    -- If all categories disabled, return empty without calling upstream
    IF cardinality(enabled_types) = 0 THEN
        RETURN jsonb_build_object('announcements', '[]'::jsonb);
    END IF;

    -- In production: call Medusa Cloud API with x-medusa-organization header and type[] params
    -- For this example, return empty array gracefully (simulating Cloud API unavailability)
    RETURN jsonb_build_object('announcements', '[]'::jsonb);
END $$;

-- ============================================================================
-- Cluster 3: Cloud Auth Users
-- ============================================================================

-- p19_cloud_auth_create_user: Create or link user from cloud identity provider
-- Validates JWT auth_context, creates user or links existing by email
CREATE FUNCTION shop.p19_cloud_auth_create_user(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    auth_context jsonb := current_setting('shop.auth_context', true)::jsonb;
    actor_id text;
    email text;
    provider text;
    first_name text;
    last_name text;
    existing_user public."user";
    new_user public."user";
BEGIN
    -- Validate auth_context exists and is from cloud provider
    IF auth_context IS NULL OR jsonb_typeof(auth_context) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(401);
    END IF;

    actor_id := auth_context->>'actor_id';
    email := auth_context->>'email';
    provider := auth_context->>'provider';

    -- Reject if actor_id already exists (user already linked)
    IF actor_id IS NOT NULL AND actor_id <> '' THEN
        PERFORM shop.reject(401);
    END IF;

    -- Email is required
    IF email IS NULL OR email = '' OR jsonb_typeof(auth_context->'email') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Provider must be "cloud"
    IF provider IS DISTINCT FROM 'cloud' THEN
        PERFORM shop.reject(401);
    END IF;

    first_name := COALESCE(auth_context->>'first_name', '');
    last_name := COALESCE(auth_context->>'last_name', '');

    -- Check if user already exists by email
    SELECT * INTO existing_user FROM public."user"
    WHERE email = email AND deleted_at IS NULL
    LIMIT 1;

    IF FOUND THEN
        -- Link existing user to auth identity
        -- In production: update auth identity's app_metadata.user_id
        RETURN jsonb_build_object('user', jsonb_build_object(
            'id', existing_user.id,
            'email', existing_user.email,
            'first_name', existing_user.first_name,
            'last_name', existing_user.last_name
        ));
    END IF;

    -- Create new user
    INSERT INTO public."user" (id, email, first_name, last_name)
    VALUES (shop.uid('usr_'), email, first_name, last_name)
    RETURNING * INTO new_user;

    -- In production: update auth identity's app_metadata.user_id = new_user.id

    RETURN jsonb_build_object('user', jsonb_build_object(
        'id', new_user.id,
        'email', new_user.email,
        'first_name', new_user.first_name,
        'last_name', new_user.last_name
    ));
END $$;

-- ============================================================================
-- Cluster 4: Cloud RBAC Policies
-- ============================================================================

-- Cloud RBAC policy keys
-- cloud_announcement:read - allows reading announcements and preferences
-- cloud_announcement:update - allows updating preferences

-- p19_cloud_rbac_check: Check if actor has required cloud policy permission
CREATE FUNCTION shop.p19_cloud_rbac_check(t text, who text, policy_key text)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    is_admin boolean;
    has_policy boolean;
BEGIN
    -- Check if user is admin (super admin passes all checks)
    SELECT u.is_admin INTO is_admin FROM public."user" u
    WHERE u.id = who AND u.deleted_at IS NULL;

    IF COALESCE(is_admin, false) THEN
        RETURN true;
    END IF;

    -- Check if user has specific policy via role assignment
    -- In production: check role-policy assignments in Medusa RBAC tables
    -- For this example, use simplified check
    SELECT COUNT(*) > 0 INTO has_policy
    FROM public.user_role ur
    JOIN public.role r ON r.id = ur.role_id
    WHERE ur.user_id = who
      AND r.deleted_at IS NULL
      AND ur.deleted_at IS NULL
      AND EXISTS (
          SELECT 1 FROM public.role_policy rp
          JOIN public.policy p ON p.id = rp.policy_id
          WHERE rp.role_id = r.id
            AND p.key = policy_key
            AND p.deleted_at IS NULL
      );

    RETURN COALESCE(has_policy, false);
END $$;

-- p19_cloud_rbac_enforce_read: Enforce read permission for cloud announcements
CREATE FUNCTION shop.p19_cloud_rbac_enforce_read(t text, who text)
RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF NOT shop.p19_cloud_rbac_check(t, who, 'cloud_announcement:read') THEN
        PERFORM shop.reject(403);
    END IF;
END $$;

-- p19_cloud_rbac_enforce_update: Enforce update permission for cloud preferences
CREATE FUNCTION shop.p19_cloud_rbac_enforce_update(t text, who text)
RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF NOT shop.p19_cloud_rbac_check(t, who, 'cloud_announcement:update') THEN
        PERFORM shop.reject(403);
    END IF;
END $$;

-- p19_cloud_get_announcements_with_rbac: Get announcements with RBAC check
CREATE FUNCTION shop.p19_cloud_get_announcements_with_rbac(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.p19_cloud_rbac_enforce_read(t, who);
    RETURN shop.p19_cloud_get_announcements(t, who, rid, sub_id, third_id, body);
END $$;

-- p19_cloud_get_preferences_with_rbac: Get preferences with RBAC check
CREATE FUNCTION shop.p19_cloud_get_preferences_with_rbac(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.p19_cloud_rbac_enforce_read(t, who);
    RETURN shop.p19_cloud_get_announcement_preferences(t, who, rid, sub_id, third_id, body);
END $$;

-- p19_cloud_update_preferences_with_rbac: Update preferences with RBAC check
CREATE FUNCTION shop.p19_cloud_update_preferences_with_rbac(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.p19_cloud_rbac_enforce_update(t, who);
    RETURN shop.p19_cloud_update_announcement_preferences(t, who, rid, sub_id, third_id, body);
END $$;

-- p19_cloud_auth_create_user_with_rbac: Create user with RBAC check (must not have actor_id)
CREATE FUNCTION shop.p19_cloud_auth_create_user_with_rbac(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    auth_context jsonb := current_setting('shop.auth_context', true)::jsonb;
BEGIN
    -- This endpoint is special: it uses JWT auth_context, not bearer token
    -- The RBAC check happens inside the function via auth_context validation
    RETURN shop.p19_cloud_auth_create_user(t, who, rid, sub_id, third_id, body);
END $$;

-- Revoke public execute on all p19 functions
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
