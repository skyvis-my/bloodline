-- p14 Authorization and policy enforcement for fulfillment sets, providers,
-- stock locations, shipping options and profiles.
-- All objects prefixed with p14_ to avoid collisions with other lanes.
--
-- This file implements role/permission checks and tenant/channel scoping
-- that were identified as gaps in the native audit
-- (guides/parity/p14_shipping/02-native-audit.md).
--
-- Gap 1: Fulfillment set RBAC (Cluster A, declarations A6/A7)
--   Medusa tests that users with fulfillment_set:update can add service zones
--   but users with only fulfillment_set:create cannot. Native uses a single
--   admin flag; these functions layer fine-grained checks using the p01 RBAC
--   infrastructure when role assignments exist, falling back to the admin flag.
--
-- Gap 2: Tenant scoping defense-in-depth
--   Existing SQL already scopes by tenant through the `t` parameter. These
--   functions provide explicit verification helpers for cross-resource checks.
--
-- Gap 3: Sales channel scoping for fulfillment provider listing
--   Validates that stock location filtering in fulfillment provider listing
--   respects tenant boundaries.

SET search_path = pg_catalog;

-- ============================================================================
-- Fulfillment set RBAC guards (addresses A6/A7)
-- ============================================================================

-- Check whether the actor has the required fulfillment_set permission.
-- operation: 'create' for fulfillment_set:create, 'update' for fulfillment_set:update,
--            'delete' for fulfillment_set:delete, 'read' for fulfillment_set:read.
--
-- Resolution order:
--   1. If p01 RBAC tables have role assignments for this user, use them.
--   2. If the user is an admin (public.user_rbac_role with admin role), allow all.
--   3. Otherwise, fall back to the application admin flag (metadata->>'admin').
--
-- Returns true if allowed, false if denied.
CREATE OR REPLACE FUNCTION shop.p14_fulfillment_set_allowed(
    t text, who text, operation text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    physical_id text;
    has_p01_roles boolean;
    allowed boolean;
BEGIN
    IF operation NOT IN ('create', 'update', 'delete', 'read') THEN
        PERFORM shop.reject(400);
    END IF;

    physical_id := shop.pid(t, who);

    -- Check p01 RBAC role assignments first
    IF EXISTS (
        SELECT FROM shop.p01_rbac_role_assignment ra
        WHERE ra.reference = 'user'
          AND ra.reference_id = who
          AND ra.deleted_at IS NULL
    ) THEN
        has_p01_roles := true;
    ELSE
        has_p01_roles := false;
    END IF;

    IF has_p01_roles THEN
        -- Use p01 permission check
        SELECT shop.p01_check_permission(who, 'fulfillment_set', operation)
        INTO allowed;
        RETURN allowed;
    END IF;

    -- Fall back: check if user has the Medusa admin role via user_rbac_role
    IF EXISTS (
        SELECT FROM public.user_rbac_role ur
        WHERE ur.user_id = physical_id
          AND ur.deleted_at IS NULL
          AND ur.rbac_role_id = 'admin'
    ) THEN
        RETURN true;
    END IF;

    -- Fall back: check the application admin flag on the user record
    SELECT EXISTS (
        SELECT FROM public."user" u
        WHERE u.id = physical_id
          AND u.metadata->>'tenant' = t
          AND u.deleted_at IS NULL
          AND u.metadata->>'admin' = 'true'
    ) INTO allowed;

    RETURN coalesce(allowed, false);
END $$;

-- Guard for service zone write operations (create/update).
-- Medusa spec A6: forbids adding a service zone without fulfillment_set:update.
-- Medusa spec A7: allows adding a service zone with fulfillment_set:update.
-- Returns void on success; raises 403 on denial.
CREATE OR REPLACE FUNCTION shop.p14_zone_write_guard(t text, who text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT shop.p14_fulfillment_set_allowed(t, who, 'update') THEN
        PERFORM shop.api_error(403, 'not_allowed',
            'You do not have permission to modify service zones.');
    END IF;
END $$;

-- Guard for fulfillment set create operations.
-- Returns void on success; raises 403 on denial.
CREATE OR REPLACE FUNCTION shop.p14_set_create_guard(t text, who text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT shop.p14_fulfillment_set_allowed(t, who, 'create') THEN
        PERFORM shop.api_error(403, 'not_allowed',
            'You do not have permission to create fulfillment sets.');
    END IF;
END $$;

-- Guard for fulfillment set delete operations.
-- Returns void on success; raises 403 on denial.
CREATE OR REPLACE FUNCTION shop.p14_set_delete_guard(t text, who text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT shop.p14_fulfillment_set_allowed(t, who, 'delete') THEN
        PERFORM shop.api_error(403, 'not_allowed',
            'You do not have permission to delete fulfillment sets.');
    END IF;
END $$;

-- ============================================================================
-- Tenant scoping defense-in-depth
-- ============================================================================

-- Verify that a fulfillment set belongs to the given tenant.
-- Returns the set's internal ID on success; raises 404 if not found or
-- belongs to a different tenant.
CREATE OR REPLACE FUNCTION shop.p14_verify_set_tenant(t text, external_id text)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text;
    found_tenant text;
BEGIN
    IF external_id IS NULL OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    internal_id := shop.pid(t, external_id);
    SELECT s.metadata->>'tenant' INTO found_tenant
    FROM public.fulfillment_set s
    WHERE s.id = internal_id AND s.deleted_at IS NULL;
    IF NOT FOUND OR found_tenant IS DISTINCT FROM t THEN
        PERFORM shop.api_error(404, 'not_found',
            format('FulfillmentSet with id: %s was not found', external_id));
    END IF;
    RETURN internal_id;
END $$;

-- Verify that a shipping option belongs to the given tenant.
-- Returns the option's internal ID on success; raises 404 if not found or
-- belongs to a different tenant.
CREATE OR REPLACE FUNCTION shop.p14_verify_option_tenant(t text, external_id text)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text;
    found_tenant text;
BEGIN
    IF external_id IS NULL OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    internal_id := shop.pid(t, external_id);
    SELECT o.metadata->>'tenant' INTO found_tenant
    FROM public.shipping_option o
    WHERE o.id = internal_id AND o.deleted_at IS NULL;
    IF NOT FOUND OR found_tenant IS DISTINCT FROM t THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN internal_id;
END $$;

-- Verify that a shipping profile belongs to the given tenant.
-- Returns the profile's internal ID on success; raises 404 if not found or
-- belongs to a different tenant.
CREATE OR REPLACE FUNCTION shop.p14_verify_profile_tenant(t text, external_id text)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text;
    found_tenant text;
BEGIN
    IF external_id IS NULL OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    internal_id := shop.pid(t, external_id);
    SELECT p.metadata->>'tenant' INTO found_tenant
    FROM public.shipping_profile p
    WHERE p.id = internal_id AND p.deleted_at IS NULL;
    IF NOT FOUND OR found_tenant IS DISTINCT FROM t THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN internal_id;
END $$;

-- Verify that a stock location belongs to the given tenant.
-- Returns the location's internal ID on success; raises 404 if not found or
-- belongs to a different tenant.
CREATE OR REPLACE FUNCTION shop.p14_verify_location_tenant(t text, external_id text)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text;
    found_tenant text;
BEGIN
    IF external_id IS NULL OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    internal_id := shop.pid(t, external_id);
    SELECT l.metadata->>'tenant' INTO found_tenant
    FROM public.stock_location l
    WHERE l.id = internal_id AND l.deleted_at IS NULL;
    IF NOT FOUND OR found_tenant IS DISTINCT FROM t THEN
        PERFORM shop.api_error(404, 'not_found',
            format('Stock location with id: %s was not found', external_id));
    END IF;
    RETURN internal_id;
END $$;

-- ============================================================================
-- Sales channel scoping for fulfillment provider listing
-- ============================================================================

-- Validate that a stock_location_id filter in fulfillment provider listing
-- belongs to the requesting tenant. Returns the internal location ID.
-- This prevents cross-tenant information leakage through the
-- GET /admin/fulfillment-providers?stock_location_id=... endpoint.
CREATE OR REPLACE FUNCTION shop.p14_verify_provider_filter_location(t text, location_external_id text)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.p14_verify_location_tenant(t, location_external_id);
END $$;

-- Check whether a stock location is linked to a specific sales channel
-- within the tenant. Returns true if linked, false otherwise.
-- Used to validate stock-location filtering by sales_channel_id.
CREATE OR REPLACE FUNCTION shop.p14_location_has_channel(t text, location_id text, channel_id text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.sales_channel_stock_location link
        JOIN public.sales_channel c ON c.id = link.sales_channel_id
        WHERE link.stock_location_id = shop.pid(t, location_id)
          AND link.sales_channel_id = shop.pid(t, channel_id)
          AND link.deleted_at IS NULL
          AND c.deleted_at IS NULL
          AND c.metadata->>'tenant' = t
    )
$$;

-- ============================================================================
-- Publishable key scoping for shipping operations
-- ============================================================================

-- Verify that a publishable key grants access to the sales channels
-- associated with a stock location. Returns true if the key has access
-- to at least one channel linked to the location, or if the location
-- has no channel restrictions.
CREATE OR REPLACE FUNCTION shop.p14_key_can_access_location(
    t text, key_external_id text, location_internal_id text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        -- Key has at least one channel linked to this location
        SELECT FROM public.publishable_api_key_sales_channel binding
        JOIN public.sales_channel_stock_location link
            ON link.sales_channel_id = binding.sales_channel_id
        WHERE binding.publishable_key_id = shop.pid(t, key_external_id)
          AND binding.deleted_at IS NULL
          AND link.stock_location_id = location_internal_id
          AND link.deleted_at IS NULL
    ) OR NOT EXISTS (
        -- Or the location has no channel links at all (open to all keys)
        SELECT FROM public.sales_channel_stock_location link
        WHERE link.stock_location_id = location_internal_id
          AND link.deleted_at IS NULL
    )
$$;

-- ============================================================================
-- Shipping option provider validation
-- ============================================================================

-- Verify that a fulfillment provider is enabled for the stock location
-- associated with a service zone. This enforces the Medusa constraint
-- that shipping options can only use providers linked to their location.
-- Addresses Cluster C declarations C11, C17.
CREATE OR REPLACE FUNCTION shop.p14_verify_provider_for_zone(
    t text, zone_internal_id text, provider_id text
) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    location_ids text[];
BEGIN
    -- Find stock locations linked to the fulfillment set of this zone
    SELECT ARRAY(
        SELECT lf.stock_location_id
        FROM public.service_zone z
        JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id
        JOIN public.location_fulfillment_set lf ON lf.fulfillment_set_id = s.id
            AND lf.deleted_at IS NULL
        WHERE z.id = zone_internal_id AND z.deleted_at IS NULL
          AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL
    ) INTO location_ids;

    IF cardinality(location_ids) = 0 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Providers (%s) are not enabled for the service location', provider_id));
    END IF;

    IF NOT EXISTS (
        SELECT FROM unnest(location_ids) lid
        WHERE EXISTS (
            SELECT FROM public.location_fulfillment_provider lp
            WHERE lp.stock_location_id = lid
              AND lp.fulfillment_provider_id = provider_id
              AND lp.deleted_at IS NULL
        )
    ) THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Providers (%s) are not enabled for the service location', provider_id));
    END IF;
END $$;

-- ============================================================================
-- Shipping profile type validation
-- ============================================================================

-- Verify that a shipping profile type is valid for the tenant.
-- Medusa supports 'custom', 'default', and 'gift_card' types.
-- The native implementation accepts any non-empty type string.
-- This function validates the type for parity with Medusa's enum.
CREATE OR REPLACE FUNCTION shop.p14_verify_profile_type(profile_type text)
RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF profile_type IS NULL OR profile_type NOT IN ('custom', 'default', 'gift_card', 'manual', 'express') THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- ============================================================================
-- Permission grants
-- ============================================================================

REVOKE EXECUTE ON FUNCTION
    shop.p14_fulfillment_set_allowed(text, text, text),
    shop.p14_zone_write_guard(text, text),
    shop.p14_set_create_guard(text, text),
    shop.p14_set_delete_guard(text, text),
    shop.p14_verify_set_tenant(text, text),
    shop.p14_verify_option_tenant(text, text),
    shop.p14_verify_profile_tenant(text, text),
    shop.p14_verify_location_tenant(text, text),
    shop.p14_verify_provider_filter_location(text, text),
    shop.p14_location_has_channel(text, text, text),
    shop.p14_key_can_access_location(text, text, text),
    shop.p14_verify_provider_for_zone(text, text, text),
    shop.p14_verify_profile_type(text)
FROM PUBLIC;
