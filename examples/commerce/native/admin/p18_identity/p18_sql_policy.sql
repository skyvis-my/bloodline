-- p18 Identity & Ops -- Authorization and Policy Behavior
-- Implements role/permission checks, publishable-key scoping, and durable command replay guards.
-- All identifiers prefixed with p18_ to avoid collision with other lanes.

-- ============================================================================
-- 1. User Authorization Policies
-- ============================================================================

-- Prevent self-deletion: Medusa returns 400 when a user tries to delete itself.
-- This extends shop.api_delete_users_one by adding an explicit check before the lock.
CREATE FUNCTION shop.p18_user_self_delete_guard(t text, who text, rid text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF rid = who AND rid <> '' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate that the actor holds policies required to grant/modify roles.
-- Medusa refuses to assign roles whose policies the actor cannot grant.
-- This checks whether the actor's own role assignments permit the requested role.
CREATE FUNCTION shop.p18_role_assignment_allowed(actor_id text, target_role_id text, scope_name text, scope_id text)
RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.user_rbac_role g
        WHERE g.user_id = actor_id AND g.deleted_at IS NULL
            AND (g.rbac_role_id = target_role_id
                 OR (strpos(g.rbac_role_id, ':') > 0
                     AND split_part(g.rbac_role_id, ':', 1) = scope_name
                     AND split_part(g.rbac_role_id, ':', 2) = scope_id))
    );
$$;

-- Check if an actor can perform an operation requiring a specific policy.
-- Returns true if the actor has the role or a scoped role matching the context.
CREATE FUNCTION shop.p18_actor_has_policy(actor_id text, required_role_id text, context_scope text, context_scope_id text)
RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    has_global boolean;
    has_scoped boolean;
BEGIN
    -- Check for global role assignment
    SELECT EXISTS (
        SELECT 1 FROM public.user_rbac_role g
        WHERE g.user_id = actor_id AND g.rbac_role_id = required_role_id
            AND strpos(g.rbac_role_id, ':') = 0 AND g.deleted_at IS NULL
    ) INTO has_global;

    IF has_global THEN RETURN true; END IF;

    -- Check for scoped role assignment
    IF context_scope IS NOT NULL AND context_scope_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.user_rbac_role g
            WHERE g.user_id = actor_id AND g.deleted_at IS NULL
                AND strpos(g.rbac_role_id, ':') > 0
                AND split_part(g.rbac_role_id, ':', 1) = context_scope
                AND split_part(g.rbac_role_id, ':', 2) = context_scope_id
                AND split_part(g.rbac_role_id, ':', 3) = required_role_id
        ) INTO has_scoped;
        RETURN has_scoped;
    END IF;

    RETURN false;
END $$;

-- ============================================================================
-- 2. API Key Authorization and Search
-- ============================================================================

-- Free-text search for API keys by title. Medusa supports q= parameter.
-- Extends shop.api_keyadmin_list with title search capability.
CREATE FUNCTION shop.p18_keyadmin_search_filter(tenant_prefix text, term text) RETURNS text
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
BEGIN
    IF term IS NULL OR term = '' THEN RETURN NULL; END IF;
    RETURN '%' || replace(replace(replace(lower(term), '!', '!!'), '%', '!%'), '_', '!_') || '%';
END $$;

-- Validate API key type: must be either "publishable" or "secret".
-- Native currently only supports publishable; this adds secret key validation.
CREATE FUNCTION shop.p18_key_type_valid(type_value jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_typeof(type_value) = 'string'
        AND (type_value #>> '{}') IN ('publishable', 'secret');
$$;

-- Generate a secret key token with sk_ prefix. Medusa uses sk_ for secret keys.
CREATE FUNCTION shop.p18_secret_token() RETURNS text
LANGUAGE sql VOLATILE SET search_path = pg_catalog AS $$
    SELECT 'sk_' || encode(public.gen_random_bytes(24), 'hex');
$$;

-- ============================================================================
-- 3. Audit Log Policy Checks
-- ============================================================================

-- Validate sort order for audit logs. Medusa only allows started_at.
CREATE FUNCTION shop.p18_audit_sort_valid(order_param text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT order_param IN ('started_at', '-started_at', '');
$$;

-- Check if actor has audit_log:read policy.
-- Medusa requires specific RBAC policy for audit log access.
CREATE FUNCTION shop.p18_audit_read_permitted(actor_id text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.user_rbac_role g
        JOIN public.rbac_role r ON r.id = CASE
            WHEN strpos(g.rbac_role_id, ':') > 0 THEN split_part(g.rbac_role_id, ':', 3)
            ELSE g.rbac_role_id
        END
        WHERE g.user_id = actor_id AND g.deleted_at IS NULL AND r.deleted_at IS NULL
            AND (r.name = 'audit_log:read' OR r.name = '*')
    );
$$;

-- ============================================================================
-- 4. Event Policy and Sensitive Event Suppression
-- ============================================================================

-- List of sensitive event names that should not appear in delivered events.
-- Medusa excludes auth.password_reset and auth.verification_requested.
CREATE FUNCTION shop.p18_event_is_sensitive(event_name text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT event_name IN ('auth.password_reset', 'auth.verification_requested',
                          'auth.user.invite', 'auth.token.refresh');
$$;

-- Check if actor has event:read policy for listing events.
CREATE FUNCTION shop.p18_event_read_permitted(actor_id text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.user_rbac_role g
        JOIN public.rbac_role r ON r.id = CASE
            WHEN strpos(g.rbac_role_id, ':') > 0 THEN split_part(g.rbac_role_id, ':', 3)
            ELSE g.rbac_role_id
        END
        WHERE g.user_id = actor_id AND g.deleted_at IS NULL AND r.deleted_at IS NULL
            AND (r.name = 'event:read' OR r.name = '*')
    );
$$;

-- Check if actor has event:payload policy for revealing hidden payloads.
CREATE FUNCTION shop.p18_event_payload_permitted(actor_id text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.user_rbac_role g
        JOIN public.rbac_role r ON r.id = CASE
            WHEN strpos(g.rbac_role_id, ':') > 0 THEN split_part(g.rbac_role_id, ':', 3)
            ELSE g.rbac_role_id
        END
        WHERE g.user_id = actor_id AND g.deleted_at IS NULL AND r.deleted_at IS NULL
            AND (r.name = 'event:payload' OR r.name = '*')
    );
$$;

-- ============================================================================
-- 5. Notification Recipient Scoping
-- ============================================================================

-- Check if a notification is visible to the requesting actor.
-- Medusa filters by recipient ID and supports broadcast (to="").
CREATE FUNCTION shop.p18_notification_visible_to(recipient text, actor_id text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT recipient = actor_id OR recipient = '';
$$;

-- Validate notification recipient filter array.
CREATE FUNCTION shop.p18_notification_recipients_valid(recipients jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
BEGIN
    IF recipients IS NULL OR jsonb_typeof(recipients) <> 'array' THEN
        RETURN true;
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(recipients) LOOP
        IF jsonb_typeof(item) <> 'string' OR octet_length(item #>> '{}') > 190 THEN
            RETURN false;
        END IF;
    END LOOP;
    RETURN true;
END $$;

-- ============================================================================
-- 6. Publishable Key Sales Channel Scoping
-- ============================================================================

-- Check if a publishable key is scoped to a specific sales channel.
-- Used for Store route authorization.
CREATE FUNCTION shop.p18_key_scoped_to_channel(key_id text, channel_id text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.publishable_api_key_sales_channel binding
        WHERE binding.publishable_key_id = key_id
            AND binding.sales_channel_id = channel_id
            AND binding.deleted_at IS NULL
    );
$$;

-- Get all sales channel IDs scoped to a publishable key.
CREATE FUNCTION shop.p18_key_channels(key_id text) RETURNS TABLE(channel_id text)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT binding.sales_channel_id
    FROM public.publishable_api_key_sales_channel binding
    WHERE binding.publishable_key_id = key_id AND binding.deleted_at IS NULL;
$$;

-- ============================================================================
-- 7. Command Replay Guards
-- ============================================================================

-- Validate idempotency key format for durable command replay.
CREATE FUNCTION shop.p18_idempotency_key_valid(key text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT key IS NOT NULL AND octet_length(key) BETWEEN 1 AND 128
        AND key !~ E'[\\x00-\\x1f\\x7f]';
$$;

-- Check if a command with this idempotency key has already been committed.
-- Returns the original result if found, preventing duplicate execution.
CREATE FUNCTION shop.p18_command_already_committed(tenant text, idempotency_key text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT c.result
    FROM critical.journal c
    WHERE c.tenant = tenant AND c.idempotency_key = idempotency_key
        AND c.committed_at IS NOT NULL
    ORDER BY c.committed_at DESC LIMIT 1;
$$;

-- ============================================================================
-- Permissions
-- ============================================================================

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;

GRANT EXECUTE ON FUNCTION
    shop.p18_user_self_delete_guard(text,text,text),
    shop.p18_role_assignment_allowed(text,text,text,text),
    shop.p18_actor_has_policy(text,text,text,text),
    shop.p18_keyadmin_search_filter(text,text),
    shop.p18_key_type_valid(jsonb),
    shop.p18_secret_token(),
    shop.p18_audit_sort_valid(text),
    shop.p18_audit_read_permitted(text),
    shop.p18_event_is_sensitive(text),
    shop.p18_event_read_permitted(text),
    shop.p18_event_payload_permitted(text),
    shop.p18_notification_visible_to(text,text),
    shop.p18_notification_recipients_valid(jsonb),
    shop.p18_key_scoped_to_channel(text,text),
    shop.p18_key_channels(text),
    shop.p18_idempotency_key_valid(text),
    shop.p18_command_already_committed(text,text)
TO shop;
