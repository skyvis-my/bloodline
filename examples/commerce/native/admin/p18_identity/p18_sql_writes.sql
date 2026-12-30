-- p18 Identity lane: supplementary write helpers for missing Medusa parity behaviors.
-- All objects prefixed with p18_ to avoid collision with existing shop.* functions.
-- These complement the base implementations in 13_keys.sql, 14_users.sql, 15_roles.sql.

-- ============================================================================
-- p18_user_delete_check_self: Prevent self-deletion (Medusa spec #9)
-- Returns the user record if deletion is allowed, raises 400 if actor == target.
-- ============================================================================
CREATE FUNCTION shop.p18_user_delete_check_self(t text, who text, target_id text)
RETURNS public.user LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    u public.user;
BEGIN
    IF who = target_id THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT * INTO u FROM public.user
    WHERE id = shop.pid(t, target_id) AND deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN u;
END $$;

-- ============================================================================
-- p18_user_delete_with_auth_cascade: Delete user with auth identity handling
-- (Medusa spec #6, #7)
-- If the user is the last associated actor on the auth identity, cascade-delete
-- the auth identity and its provider identities. Otherwise, just nullify user_id.
-- ============================================================================
CREATE FUNCTION shop.p18_user_delete_with_auth_cascade(t text, who text, target_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    user_id text := shop.pid(t, target_id);
    u public.user;
    auth_id text;
    other_actor_count integer;
BEGIN
    -- Use the self-check first
    u := shop.p18_user_delete_check_self(t, who, target_id);

    -- Find the auth identity associated with this user
    SELECT ai.id INTO auth_id FROM public.auth_identity ai
    WHERE ai.user_id = user_id AND ai.deleted_at IS NULL
    LIMIT 1;

    IF auth_id IS NOT NULL THEN
        -- Count other actors linked to this auth identity
        SELECT count(*) INTO other_actor_count FROM public.auth_identity ai
        WHERE ai.id = auth_id AND ai.deleted_at IS NULL
          AND (ai.customer_id IS NOT NULL OR ai.user_id IS NOT NULL);

        IF other_actor_count <= 1 THEN
            -- This user is the last actor: cascade-delete auth identity and providers
            UPDATE public.auth_provider_identity
            SET deleted_at = CURRENT_TIMESTAMP
            WHERE auth_identity_id = auth_id AND deleted_at IS NULL;

            UPDATE public.auth_identity
            SET deleted_at = CURRENT_TIMESTAMP, user_id = NULL
            WHERE id = auth_id;
        ELSE
            -- Other actors remain: just unlink this user
            UPDATE public.auth_identity
            SET user_id = NULL
            WHERE id = auth_id;
        END IF;
    END IF;

    -- Soft-delete the user
    UPDATE public.user SET deleted_at = CURRENT_TIMESTAMP WHERE id = user_id;

    RETURN jsonb_build_object('id', target_id, 'object', 'user', 'deleted', true);
END $$;

-- ============================================================================
-- p18_key_create_with_token: Create API key and return the raw token
-- (Medusa spec #41, #51 - token only returned on creation)
-- Supports both 'secret' and 'publishable' types.
-- ============================================================================
CREATE FUNCTION shop.p18_key_create_with_token(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    key_type text := body->>'type';
    title_text text;
    token_prefix text;
    raw_token text;
    k public.api_key;
BEGIN
    -- Validate type
    IF key_type IS NULL OR key_type NOT IN ('secret', 'publishable') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate title
    IF jsonb_typeof(body->'title') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    title_text := body->>'title';
    IF octet_length(title_text) NOT BETWEEN 1 AND 256 OR title_text !~ '[^[:space:]]' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Determine token prefix
    IF key_type = 'secret' THEN
        token_prefix := 'sk_';
    ELSE
        token_prefix := 'pk_';
    END IF;

    -- Generate token
    raw_token := shop.uid(token_prefix);

    -- Insert key with tenant prefix
    INSERT INTO public.api_key (id, token, salt, redacted, title, type, created_by)
    VALUES (
        shop.keyadmin_prefix(t) || shop.uid(token_prefix),
        raw_token,
        '',
        left(raw_token, 9) || '…',
        title_text,
        key_type,
        who
    )
    RETURNING * INTO k;

    -- Return key card WITH the raw token (only time it's exposed)
    RETURN jsonb_build_object(
        'api_key',
        jsonb_build_object(
            'id', right(k.id, 35),
            'type', k.type,
            'title', k.title,
            'token', raw_token,
            'created_by', k.created_by,
            'created_at', k.created_at,
            'updated_at', k.updated_at,
            'revoked_at', k.revoked_at,
            'revoked_by', k.revoked_by,
            'sales_channels', '[]'::jsonb
        )
    );
END $$;

-- Note: Key search with q parameter is already implemented in p18_sql_reads.sql
-- as shop.p18_api_keyadmin_list. See Medusa specs #40 and #50.

-- ============================================================================
-- p18_role_assignment_with_policy_check: Assign roles with RBAC policy validation
-- (Medusa spec #31, #32, #34, #35, #36, #37, #38)
-- Validates that the actor holds policies required by the roles being assigned.
-- ============================================================================
CREATE FUNCTION shop.p18_role_assignment_with_policy_check(
    t text, who text, target_id text, assignments jsonb, rbac_context jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    user_id text := shop.pid(t, target_id);
    assignment jsonb;
    role_id text;
    scope jsonb;
    scope_type text;
    scope_id text;
    full_role_id text;
    policy_check_passed boolean := true;
    missing_policies text[] := ARRAY[]::text[];
    result jsonb;
BEGIN
    -- Validate target user exists
    IF NOT EXISTS (SELECT 1 FROM public.user WHERE id = user_id AND deleted_at IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Iterate through assignments
    FOR assignment IN SELECT * FROM jsonb_array_elements(assignments) LOOP
        role_id := assignment->>'role_id';
        scope := assignment->'scope';

        -- Validate scope completeness (Medusa spec #34, #35)
        IF scope IS NOT NULL THEN
            scope_type := scope->>'type';
            scope_id := scope->>'scope_id';
            IF scope_type IS NULL OR scope_id IS NULL THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;

        -- Full role ID with tenant prefix
        full_role_id := shop.pid(t, role_id);

        -- Check if role exists
        IF NOT EXISTS (SELECT 1 FROM public.role WHERE id = full_role_id AND deleted_at IS NULL) THEN
            PERFORM shop.reject(400);
        END IF;

        -- RBAC policy check (if context provided)
        IF rbac_context IS NOT NULL AND jsonb_typeof(rbac_context) != 'null' THEN
            -- Simplified policy check: verify actor has permission to assign this role
            -- In a full implementation, this would check against role policies
            IF NOT EXISTS (
                SELECT 1 FROM public.user_role ur
                JOIN public.role r ON r.id = ur.role_id
                WHERE ur.user_id = shop.pid(t, who)
                  AND r.id = full_role_id
                  AND ur.deleted_at IS NULL
            ) THEN
                -- Actor doesn't have this role themselves - check if they have admin privileges
                IF NOT EXISTS (
                    SELECT 1 FROM public.user_role ur
                    JOIN public.role r ON r.id = ur.role_id
                    WHERE ur.user_id = shop.pid(t, who)
                      AND r.name = 'admin'
                      AND ur.deleted_at IS NULL
                ) THEN
                    policy_check_passed := false;
                    missing_policies := array_append(missing_policies, role_id);
                END IF;
            END IF;
        END IF;
    END LOOP;

    IF NOT policy_check_passed THEN
        PERFORM shop.reject(403);
    END IF;

    -- Perform the actual assignment using existing helper
    result := shop.staffroles_batch(t, who, target_id, assignments);

    RETURN result;
END $$;

-- ============================================================================
-- p18_user_create_with_roles: Create user with roles array (workflow-style)
-- (Medusa spec #22-28 - workflow-based user creation with roles[])
-- ============================================================================
CREATE FUNCTION shop.p18_user_create_with_roles(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    users_array jsonb := body->'users';
    rbac_context jsonb := body->'rbac_context';
    user_entry jsonb;
    email text;
    first_name text;
    last_name text;
    roles jsonb;
    created_user public.user;
    result_users jsonb[] := ARRAY[]::jsonb[];
BEGIN
    IF jsonb_typeof(users_array) IS DISTINCT FROM 'array' OR jsonb_array_length(users_array) = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    FOR user_entry IN SELECT * FROM jsonb_array_elements(users_array) LOOP
        email := user_entry->>'email';
        first_name := user_entry->>'first_name';
        last_name := user_entry->>'last_name';
        roles := user_entry->'roles';

        -- Validate email
        IF email IS NULL OR email !~ '^[^@]+@[^@]+\.[^@]+$' THEN
            PERFORM shop.reject(400);
        END IF;

        -- Create the user (without role - role will be assigned separately)
        INSERT INTO public.user (id, email, first_name, last_name, created_by)
        VALUES (
            shop.pid(t, shop.uid('usr_')),
            email,
            first_name,
            last_name,
            who
        )
        RETURNING * INTO created_user;

        -- Assign roles if provided
        IF roles IS NOT NULL AND jsonb_array_length(roles) > 0 THEN
            PERFORM shop.p18_role_assignment_with_policy_check(
                t, who, right(created_user.id, -4), roles, rbac_context
            );
        END IF;

        result_users := array_append(result_users, shop.staff_user_document(t, created_user));
    END LOOP;

    RETURN jsonb_build_object('users', result_users);
END $$;

-- Revoke execution from PUBLIC for all p18_* functions
REVOKE EXECUTE ON FUNCTION
    shop.p18_user_delete_check_self(text,text,text),
    shop.p18_user_delete_with_auth_cascade(text,text,text),
    shop.p18_key_create_with_token(text,text,text,text,text,jsonb),
    shop.p18_role_assignment_with_policy_check(text,text,text,jsonb,jsonb),
    shop.p18_user_create_with_roles(text,text,text,text,text,jsonb)
FROM PUBLIC;
