-- P15 Authorization and policy enforcement for customers, groups, invites.
-- All objects prefixed with p15_ to avoid collisions with other lanes.
--
-- This file implements role/permission checks and publishable-key scoping
-- that were identified as gaps in the native audit (guides/parity/p15_customer/02-native-audit.md).
--
-- Gap 4: Invite RBAC policy checks on inviter
--   - shop.p15_inviter_can_grant: Check if actor holds policies for a role
--   - shop.p15_validate_invite_roles: Validate all invite roles against inviter permissions
--
-- Sales channel scoping for publishable keys:
--   - shop.p15_key_has_channel_access: Verify key grants access to channels
--   - shop.p15_key_channels: List channels accessible by a key

-- ============================================================================
-- Invite RBAC policy enforcement (Gap 4 from native audit)
-- ============================================================================

-- Check whether an actor can grant a specific role (optionally scoped).
-- Returns true if the actor holds matching policies, false otherwise.
-- Super admin bypasses all checks.
CREATE FUNCTION shop.p15_inviter_can_grant(
    t text, actor text, role_id text,
    scope_type text DEFAULT NULL, scope_id text DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    has_permission boolean;
BEGIN
    -- Super admin can grant any role
    IF EXISTS (
        SELECT FROM public.user_rbac_role ur
        JOIN public.rbac_role r ON r.id = ur.rbac_role_id
        WHERE ur.user_id = shop.pid(t, actor)
          AND ur.deleted_at IS NULL
          AND r.deleted_at IS NULL
          AND r.name = 'admin'
    ) THEN
        RETURN true;
    END IF;

    -- Check if actor has a role assignment covering this role
    IF scope_type IS NULL OR scope_type = '' THEN
        -- Unscoped role: check if actor has any role with matching name
        SELECT EXISTS (
            SELECT FROM public.user_rbac_role ur
            JOIN public.rbac_role r ON r.id = ur.rbac_role_id
            WHERE ur.user_id = shop.pid(t, actor)
              AND ur.deleted_at IS NULL
              AND r.deleted_at IS NULL
              AND r.name = role_id
        ) INTO has_permission;
        RETURN has_permission;
    END IF;

    -- Scoped role: check if actor has a role with matching scope
    SELECT EXISTS (
        SELECT FROM public.user_rbac_role ur
        JOIN public.rbac_role r ON r.id = ur.rbac_role_id
        WHERE ur.user_id = shop.pid(t, actor)
          AND ur.deleted_at IS NULL
          AND r.deleted_at IS NULL
          AND r.name = role_id
          AND ur.scope_type = scope_type
          AND ur.scope_id = shop.pid(t, scope_id)
    ) INTO has_permission;

    RETURN has_permission;
END $$;

-- Validate that an inviter can grant all requested role assignments.
-- Raises 403 if any role cannot be granted by the inviter.
-- This closes Gap 4: "Invite RBAC policy checks on inviter" from the native audit.
CREATE FUNCTION shop.p15_validate_invite_roles(t text, inviter text, entries jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    entry jsonb;
    seat_role text;
    scope_value jsonb;
    store_id text;
    can_grant boolean;
BEGIN
    IF jsonb_typeof(entries) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;

    FOR entry IN SELECT value FROM jsonb_array_elements(entries) LOOP
        seat_role := entry->>'role_id';

        IF jsonb_typeof(entry) IS DISTINCT FROM 'object'
           OR entry - ARRAY['role_id', 'scopes'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;

        IF NOT (entry ? 'scopes') THEN
            -- Unscoped role: check if inviter can grant it
            can_grant := shop.p15_inviter_can_grant(t, inviter, seat_role);
            IF NOT can_grant THEN
                PERFORM shop.api_error(403, 'not_allowed',
                    'You do not have permission to assign these roles.');
            END IF;
            CONTINUE;
        END IF;

        -- Scoped role: validate each scope
        IF jsonb_typeof(entry->'scopes') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;

        FOR scope_value IN SELECT value FROM jsonb_array_elements(entry->'scopes') LOOP
            store_id := scope_value->>'id';

            IF jsonb_typeof(scope_value) IS DISTINCT FROM 'object'
               OR scope_value - ARRAY['type', 'id'] <> '{}'::jsonb
               OR scope_value->>'type' IS DISTINCT FROM 'store'
               OR jsonb_typeof(scope_value->'id') IS DISTINCT FROM 'string'
               OR COALESCE(store_id, '') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
                PERFORM shop.reject(400);
            END IF;

            -- Check if inviter can grant this role in this scope
            can_grant := shop.p15_inviter_can_grant(t, inviter, seat_role, 'store', store_id);
            IF NOT can_grant THEN
                PERFORM shop.api_error(403, 'not_allowed',
                    'You do not have permission to assign these roles.');
            END IF;
        END LOOP;
    END LOOP;
END $$;

-- ============================================================================
-- Sales channel scoping helpers for publishable keys
-- ============================================================================

-- Verify that a publishable key grants access to specific sales channels.
-- Returns true only if ALL requested channels are accessible via the key.
CREATE FUNCTION shop.p15_key_has_channel_access(t text, key_id text, channel_ids text[])
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT NOT EXISTS (
        SELECT FROM unnest(channel_ids) AS cid(id)
        WHERE NOT EXISTS (
            SELECT FROM public.publishable_api_key_sales_channel binding
            JOIN public.sales_channel c ON c.id = binding.sales_channel_id
            WHERE binding.publishable_key_id = shop.pid(t, key_id)
              AND binding.deleted_at IS NULL
              AND c.id = shop.pid(t, cid.id)
              AND c.deleted_at IS NULL
              AND c.metadata->>'tenant' = t
        )
    )
$$;

-- Get sales channels accessible by a publishable key.
-- Returns array of {id, name} objects ordered by channel id.
CREATE FUNCTION shop.p15_key_channels(t text, key_id text)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name) ORDER BY c.id), '[]'::jsonb)
    FROM public.publishable_api_key_sales_channel binding
    JOIN public.sales_channel c ON c.id = binding.sales_channel_id
    WHERE binding.publishable_key_id = shop.pid(t, key_id)
      AND binding.deleted_at IS NULL
      AND c.deleted_at IS NULL
      AND c.metadata->>'tenant' = t
$$;

-- Revoke execute permissions from PUBLIC on new policy functions
REVOKE EXECUTE ON FUNCTION
    shop.p15_inviter_can_grant(text,text,text,text,text),
    shop.p15_validate_invite_roles(text,text,jsonb),
    shop.p15_key_has_channel_access(text,text,text[]),
    shop.p15_key_channels(text,text)
FROM PUBLIC;
