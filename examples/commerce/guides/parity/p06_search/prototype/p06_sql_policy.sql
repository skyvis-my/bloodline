-- P06 Search Engine Authorization Policy
-- Provides RBAC permission checks and publishable-key sales-channel scoping
-- for search and index operations. Reuses existing Medusa public tables.
-- All identifiers prefixed with p06_ to avoid collision with other lanes.

-- ============================================================================
-- RBAC Permission Checks for Search Index Operations
-- ============================================================================

-- Check if the current actor has the search_index:read permission.
-- Returns true if the actor is a super-admin or has the specific permission.
CREATE FUNCTION shop.p06_can_read_search_index(t text, who text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    is_super boolean;
BEGIN
    -- Super-admin bypasses all permission checks
    SELECT EXISTS (
        SELECT 1 FROM public."user" u
        WHERE u.id = shop.pid(t, who) AND u.metadata->>'tenant' = t
            AND u.deleted_at IS NULL AND (u.is_admin = true OR u.metadata->>'is_super_admin' = 'true')
    ) INTO is_super;

    IF is_super THEN RETURN true; END IF;

    -- Check explicit search_index:read permission via user roles
    RETURN EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL
            AND r.name = 'search-index-manager'
    );
END $$;

-- Check if the current actor has the search_index_sync:create permission.
CREATE FUNCTION shop.p06_can_create_search_sync(t text, who text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    is_super boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM public."user" u
        WHERE u.id = shop.pid(t, who) AND u.metadata->>'tenant' = t
            AND u.deleted_at IS NULL AND (u.is_admin = true OR u.metadata->>'is_super_admin' = 'true')
    ) INTO is_super;

    IF is_super THEN RETURN true; END IF;

    RETURN EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL
            AND r.name = 'search-index-manager'
    );
END $$;

-- Check if the current actor has the search_index:delete permission.
CREATE FUNCTION shop.p06_can_delete_search_index(t text, who text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    is_super boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM public."user" u
        WHERE u.id = shop.pid(t, who) AND u.metadata->>'tenant' = t
            AND u.deleted_at IS NULL AND (u.is_admin = true OR u.metadata->>'is_super_admin' = 'true')
    ) INTO is_super;

    IF is_super THEN RETURN true; END IF;

    RETURN EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL
            AND r.name = 'search-index-manager'
    );
END $$;

-- Check if the current actor has the index_engine:update permission.
CREATE FUNCTION shop.p06_can_update_index_engine(t text, who text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    is_super boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM public."user" u
        WHERE u.id = shop.pid(t, who) AND u.metadata->>'tenant' = t
            AND u.deleted_at IS NULL AND (u.is_admin = true OR u.metadata->>'is_super_admin' = 'true')
    ) INTO is_super;

    IF is_super THEN RETURN true; END IF;

    -- search-index-updater role has only index_engine:update permission
    RETURN EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL
            AND r.name IN ('search-index-manager', 'search-index-updater')
    );
END $$;

-- ============================================================================
-- Entity Readability Filter for Admin Search (RBAC)
-- ============================================================================

-- Returns a JSONB array of entity names the actor can read.
-- Implements filterReadableEntities logic from Medusa's admin search.
-- When the actor has no special roles, returns empty array (200 with empty results).
CREATE FUNCTION shop.p06_readable_search_entities(t text, who text, requested_entities jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    is_super boolean;
    result jsonb := '[]'::jsonb;
    entity text;
    readable_entities text[];
BEGIN
    -- Super-admin can read all entities
    SELECT EXISTS (
        SELECT 1 FROM public."user" u
        WHERE u.id = shop.pid(t, who) AND u.metadata->>'tenant' = t
            AND u.deleted_at IS NULL AND (u.is_admin = true OR u.metadata->>'is_super_admin' = 'true')
    ) INTO is_super;

    IF is_super THEN
        -- Return all requested entities in order
        IF requested_entities IS NOT NULL AND jsonb_typeof(requested_entities) = 'array' THEN
            RETURN requested_entities;
        END IF;
        -- Default: return all registered entities
        RETURN '["order","customer","product","price_list"]'::jsonb;
    END IF;

    -- Build list of readable entities based on role permissions
    -- Product reader role
    IF EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL AND r.name = 'product-reader'
    ) THEN
        readable_entities := array_append(readable_entities, 'product');
    END IF;

    -- Customer reader role
    IF EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL AND r.name = 'customer-reader'
    ) THEN
        readable_entities := array_append(readable_entities, 'customer');
        readable_entities := array_append(readable_entities, 'customer_directory');
    END IF;

    -- Price list reader role
    IF EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL AND r.name = 'price-list-reader'
    ) THEN
        readable_entities := array_append(readable_entities, 'price_list');
    END IF;

    -- API key reader role (maps to api_key graph entity)
    IF EXISTS (
        SELECT 1 FROM public.user_role ur
        JOIN public.role r ON r.id = ur.role_id AND r.deleted_at IS NULL
        WHERE ur.user_id = shop.pid(t, who) AND ur.deleted_at IS NULL AND r.name = 'api-key-reader'
    ) THEN
        readable_entities := array_append(readable_entities, 'publishable_api_key');
        readable_entities := array_append(readable_entities, 'secret_api_key');
    END IF;

    -- If no roles at all, return empty array (200 with empty results, not 403)
    IF cardinality(readable_entities) = 0 THEN
        RETURN '[]'::jsonb;
    END IF;

    -- Filter requested entities against readable ones, preserving request order
    IF requested_entities IS NOT NULL AND jsonb_typeof(requested_entities) = 'array' THEN
        FOR i IN 0..jsonb_array_length(requested_entities) - 1 LOOP
            entity := requested_entities->>i;
            IF entity = ANY(readable_entities) THEN
                result := result || jsonb_build_array(entity);
            END IF;
        END LOOP;
        RETURN result;
    END IF;

    -- No explicit request: return all readable entities
    RETURN to_jsonb(readable_entities);
END $$;

-- ============================================================================
-- Publishable Key Sales Channel Scoping for Store Search
-- ============================================================================

-- Returns the sales channel IDs associated with a publishable API key.
-- Used to scope store search results to only products in those channels.
CREATE FUNCTION shop.p06_publishable_key_channels(pk_id text)
RETURNS text[] LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        ARRAY_AGG(DISTINCT c.id ORDER BY c.id),
        '{}'::text[]
    )
    FROM public.publishable_api_key_sales_channel binding
    JOIN public.sales_channel c ON c.id = binding.sales_channel_id
    WHERE binding.publishable_key_id = pk_id
        AND binding.deleted_at IS NULL
        AND c.deleted_at IS NULL;
$$;

-- Validates that a publishable key has at least one sales channel configured.
-- Returns false if the key has no channels (which would cause a 400 error in Medusa).
CREATE FUNCTION shop.p06_publishable_key_has_channels(pk_id text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.publishable_api_key_sales_channel binding
        JOIN public.sales_channel c ON c.id = binding.sales_channel_id
        WHERE binding.publishable_key_id = pk_id
            AND binding.deleted_at IS NULL
            AND c.deleted_at IS NULL
    );
$$;

-- Checks if a product is visible through any of the given sales channels.
-- Returns true if the product is assigned to at least one of the channels.
CREATE FUNCTION shop.p06_product_in_channels(product_id text, channel_ids text[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.product_sales_channel psc
        WHERE psc.product_id = product_id
            AND psc.deleted_at IS NULL
            AND psc.sales_channel_id = ANY(channel_ids)
    );
$$;

-- ============================================================================
-- Store Search Entity Validation
-- ============================================================================

-- Checks if an entity is opted into store search via configuration.
-- In Medusa, this is done via configureStoreSearch(). For this example,
-- we use a simple registry table.
CREATE TABLE IF NOT EXISTS shop.p06_store_search_entities (
    tenant text NOT NULL,
    entity text NOT NULL,
    PRIMARY KEY (tenant, entity)
);

-- Returns true if the entity is configured for store search.
CREATE FUNCTION shop.p06_is_store_search_entity(t text, entity text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM shop.p06_store_search_entities
        WHERE tenant = t AND entity = $2
    );
$$;

-- ============================================================================
-- Index Name Resolution
-- ============================================================================

-- Resolves an external index name (e.g., "product") to the internal index name.
-- Returns NULL if the index is not registered for this tenant.
CREATE FUNCTION shop.p06_resolve_index_name(t text, external_name text)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT i.name
    FROM public.search_index i
    WHERE i.name = 'bloodline:' || length(t)::text || ':' || t || ':' || external_name
        AND i.deleted_at IS NULL
    LIMIT 1;
$$;

-- Checks if an index exists and is registered.
CREATE FUNCTION shop.p06_index_exists(t text, external_name text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.search_index i
        WHERE i.name = 'bloodline:' || length(t)::text || ':' || t || ':' || external_name
            AND i.deleted_at IS NULL
    );
$$;

-- ============================================================================
-- Grant permissions to shop role for new objects
-- ============================================================================

GRANT SELECT ON shop.p06_store_search_entities TO shop;
GRANT INSERT ON shop.p06_store_search_entities TO shop;
GRANT DELETE ON shop.p06_store_search_entities TO shop;

REVOKE EXECUTE ON FUNCTION
    shop.p06_can_read_search_index(text,text),
    shop.p06_can_create_search_sync(text,text),
    shop.p06_can_delete_search_index(text,text),
    shop.p06_can_update_index_engine(text,text),
    shop.p06_readable_search_entities(text,text,jsonb),
    shop.p06_publishable_key_channels(text),
    shop.p06_publishable_key_has_channels(text),
    shop.p06_product_in_channels(text,text[]),
    shop.p06_is_store_search_entity(text,text),
    shop.p06_resolve_index_name(text,text),
    shop.p06_index_exists(text,text)
FROM PUBLIC;
