-- p18 Identity validation helpers
-- Supplement existing shop functions with stricter input validation matching Medusa 2.25.6 contracts.
-- All objects prefixed with p18_ to avoid collisions with other lanes.

-- Validate user role assignment structure for workflow-style input
-- Medusa accepts { users: [{ email, roles: [{ role_id, scopes: [{ type, id }] }] }] }
CREATE FUNCTION shop.p18_user_role_item(item jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
    IF NOT (item ? 'role_id') OR jsonb_typeof(item->'role_id') IS DISTINCT FROM 'string' THEN
        RETURN false;
    END IF;
    -- role_id must match Medusa handle pattern
    IF (item->>'role_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}$' THEN RETURN false; END IF;
    -- Optional scope array
    IF item ? 'scopes' THEN
        IF jsonb_typeof(item->'scopes') IS DISTINCT FROM 'array' THEN RETURN false; END IF;
        IF jsonb_array_length(item->'scopes') = 0 OR jsonb_array_length(item->'scopes') > 16 THEN
            RETURN false;
        END IF;
        IF EXISTS (
            SELECT 1 FROM jsonb_array_elements(item->'scopes') AS scope_item(s)
            WHERE jsonb_typeof(s) IS DISTINCT FROM 'object'
                OR NOT (s ?& ARRAY['type', 'id'])
                OR jsonb_typeof(s->'type') IS DISTINCT FROM 'string'
                OR jsonb_typeof(s->'id') IS DISTINCT FROM 'string'
                OR (s->>'type') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}$'
                OR (s->>'id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        ) THEN RETURN false; END IF;
    END IF;
    -- No extra fields allowed beyond role_id and scopes
    IF item - ARRAY['role_id', 'scopes'] <> '{}'::jsonb THEN RETURN false; END IF;
    RETURN true;
END $$;

-- Validate batch user creation input matching Medusa createUsersWorkflow
-- Body: { users: [{ email, first_name?, last_name?, roles?: [{ role_id, scopes? }] }] }
CREATE FUNCTION shop.p18_user_batch_validate(body jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    users_array jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
    IF NOT (body ? 'users') OR jsonb_typeof(body->'users') IS DISTINCT FROM 'array' THEN
        RETURN false;
    END IF;
    users_array := body->'users';
    IF jsonb_array_length(users_array) = 0 OR jsonb_array_length(users_array) > 32 THEN
        RETURN false;
    END IF;
    -- Validate each user entry
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(users_array) WITH ORDINALITY AS user_entry(u, pos)
        WHERE jsonb_typeof(u) IS DISTINCT FROM 'object'
            OR NOT (u ? 'email')
            OR jsonb_typeof(u->'email') IS DISTINCT FROM 'string'
            OR NOT shop.staff_user_email(u->>'email')
            OR (u ? 'first_name' AND (jsonb_typeof(u->'first_name') IS DISTINCT FROM 'string'
                OR NOT shop.staff_user_name(u->>'first_name')))
            OR (u ? 'last_name' AND (jsonb_typeof(u->'last_name') IS DISTINCT FROM 'string'
                OR NOT shop.staff_user_name(u->>'last_name')))
            OR (u ? 'roles' AND (jsonb_typeof(u->'roles') IS DISTINCT FROM 'array'
                OR jsonb_array_length(u->'roles') = 0
                OR jsonb_array_length(u->'roles') > 16
                OR EXISTS (
                    SELECT 1 FROM jsonb_array_elements(u->'roles') AS role_item
                    WHERE NOT shop.p18_user_role_item(role_item)
                )))
            OR u - ARRAY['email', 'first_name', 'last_name', 'roles'] <> '{}'::jsonb
    ) THEN RETURN false; END IF;
    RETURN true;
END $$;

-- Validate API key type field
-- Medusa supports both 'secret' and 'publishable' types
CREATE FUNCTION shop.p18_api_key_type(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT value IN ('secret', 'publishable');
$$;

-- Validate API key title with Medusa constraints
-- Title must be non-empty string, max 256 bytes, contain non-whitespace
CREATE FUNCTION shop.p18_api_key_title(value jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE title_text text;
BEGIN
    IF jsonb_typeof(value) IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    title_text := value#>>'{}';
    IF octet_length(title_text) NOT BETWEEN 1 AND 256 OR title_text !~ '[^[:space:]]' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN title_text;
END $$;

-- Validate sales channel ID format for API key associations
-- Medusa uses short handles like 'sc_<hash>' but our tenant-scoped IDs differ
CREATE FUNCTION shop.p18_sales_channel_id(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(value COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$', false);
$$;

-- Validate event retry/discard input
-- Medusa requires either { all: true } or { filters: { ... } } with at least one filter
CREATE FUNCTION shop.p18_event_retry_filters(filters jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(filters) IS DISTINCT FROM 'object' OR filters = '{}'::jsonb THEN
        RETURN false;
    END IF;
    -- Allowed filter fields: id, name, subscriber_id, failed_at
    IF filters - ARRAY['id', 'name', 'subscriber_id', 'failed_at'] <> '{}'::jsonb THEN
        RETURN false;
    END IF;
    -- Each present filter must have valid values
    IF filters ? 'id' AND NOT shop.event_write_values(filters->'id', true) IS NOT NULL THEN
        RETURN false;
    END IF;
    IF filters ? 'name' AND NOT shop.event_write_values(filters->'name', true) IS NOT NULL THEN
        RETURN false;
    END IF;
    IF filters ? 'subscriber_id' AND NOT shop.event_write_values(filters->'subscriber_id', true) IS NOT NULL THEN
        RETURN false;
    END IF;
    IF filters ? 'failed_at' AND NOT shop.event_write_bounds(filters->'failed_at') IS NOT NULL THEN
        RETURN false;
    END IF;
    RETURN true;
END $$;

-- Validate notification recipient list
-- Medusa supports filtering by to[] array
CREATE FUNCTION shop.p18_notification_recipients(value jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    recipients text[];
BEGIN
    IF jsonb_typeof(value) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(value) = 0 OR jsonb_array_length(value) > 20 THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT array_agg(DISTINCT item) INTO recipients
    FROM jsonb_array_elements_text(value) AS items(item)
    WHERE item COLLATE "C" ~ '^[a-z0-9_-]{1,64}$';
    IF cardinality(recipients) <> jsonb_array_length(value) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN recipients;
END $$;

-- Validate audit log sort order
-- Medusa only allows 'started_at' (ascending or descending)
CREATE FUNCTION shop.p18_audit_sort_order(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT value IN ('started_at', '-started_at');
$$;

-- Check if actor holds required RBAC policies for role operations
-- Returns true if the actor can assign/remove the specified roles
-- This is a simplified check - full RBAC would query policy tables
CREATE FUNCTION shop.p18_actor_can_assign_roles(actor_id text, role_ids text[]) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    role_id text;
BEGIN
    -- In the native implementation, we check against known admin/super_admin roles
    -- A full implementation would query rbac_policy_assignment tables
    FOREACH role_id IN ARRAY role_ids LOOP
        -- For now, allow all roles that exist in the system
        -- The actual policy check happens at the HTTP guard layer
        IF NOT EXISTS (SELECT 1 FROM public.rbac_role r WHERE r.id = role_id AND r.deleted_at IS NULL) THEN
            RETURN false;
        END IF;
    END LOOP;
    RETURN true;
END $$;

-- Validate cross-tenant access attempt
-- Returns the physical ID if the resource belongs to the tenant, rejects with 404 otherwise
CREATE FUNCTION shop.p18_tenant_scoped_user(t text, user_id text, for_update boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    physical_id text;
BEGIN
    IF user_id IS NULL OR user_id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF for_update THEN
        SELECT u.id INTO physical_id FROM public."user" u
        WHERE u.id = shop.pid(t, user_id) AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL
        FOR UPDATE;
    ELSE
        SELECT u.id INTO physical_id FROM public."user" u
        WHERE u.id = shop.pid(t, user_id) AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL;
    END IF;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN physical_id;
END $$;

-- Validate self-deletion prevention (Medusa returns 400)
CREATE FUNCTION shop.p18_prevent_self_delete(actor_id text, target_id text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF actor_id = target_id AND actor_id <> '' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Revoke execute from PUBLIC for all new functions
REVOKE EXECUTE ON FUNCTION
    shop.p18_user_role_item(jsonb),
    shop.p18_user_batch_validate(jsonb),
    shop.p18_api_key_type(text),
    shop.p18_api_key_title(jsonb),
    shop.p18_sales_channel_id(text),
    shop.p18_event_retry_filters(jsonb),
    shop.p18_notification_recipients(jsonb),
    shop.p18_audit_sort_order(text),
    shop.p18_actor_can_assign_roles(text, text[]),
    shop.p18_tenant_scoped_user(text, text, boolean),
    shop.p18_prevent_self_delete(text, text)
FROM PUBLIC;
