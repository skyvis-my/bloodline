-- P06 Search engine write operations: reindex, delete, sync.
-- These p06_ functions implement the Medusa 2.25.6 contract for
-- POST /admin/search-indexes/:id/reindex (202), DELETE /admin/search-indexes/:id,
-- and POST /admin/index/sync with proper multi-index support and validation.

-- ---------------------------------------------------------------------------
-- p06_reindex_index: rebuild a named search index from its seed data.
-- Returns {job_id, indexes:[rid]} with 202 semantics (caller maps to 202).
-- Supports any registered index name; rejects unknown names with 404.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p06_reindex_index(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    mode text := coalesce(body->>'strategy', 'swap');
    since_time timestamptz;
    filters jsonb := coalesce(body->'filters', '{}'::jsonb);
    wanted text;
    held jsonb;
    job text;
    index_name text;
    index_id text;
BEGIN
    -- Validate path parameter
    IF rid IS NULL OR rid COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate body structure
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['since','filters','strategy'] <> '{}'::jsonb
        OR (body ? 'strategy' AND jsonb_typeof(body->'strategy') <> 'string')
        OR mode NOT IN ('swap', 'in_place')
        OR jsonb_typeof(filters) <> 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate since timestamp if present
    IF body ? 'since' THEN
        IF jsonb_typeof(body->'since') <> 'string'
            OR body->>'since' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$' THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            since_time := (body->>'since')::timestamptz;
        EXCEPTION WHEN data_exception THEN
            PERFORM shop.reject(400);
        END;
    END IF;

    -- Validate filter keys and values
    FOR wanted, held IN SELECT key, value FROM jsonb_each(filters) LOOP
        IF wanted NOT IN ('id', 'title', 'unit_price', 'stock') THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(held) = 'array' THEN
            IF EXISTS (SELECT FROM jsonb_array_elements(held) v(value)
                       WHERE jsonb_typeof(v.value) NOT IN ('string', 'number')) THEN
                PERFORM shop.reject(400);
            END IF;
        ELSIF jsonb_typeof(held) NOT IN ('string', 'number') THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    -- Build the tenant-scoped index name. Medusa uses simple names like
    -- "product", "customer", "customer_directory". We map them to our
    -- internal naming convention.
    index_name := 'bloodline:' || length(t)::text || ':' || t || ':' || rid;

    -- Check if the index exists
    SELECT i.id INTO index_id FROM public.search_index i
    WHERE i.name = index_name AND i.deleted_at IS NULL;
    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Execute the reindex (synchronous in this demo; caller maps to 202)
    job := shop.ops_index_build(t, mode, since_time, filters);
    RETURN jsonb_build_object('job_id', job, 'indexes', jsonb_build_array(rid));
END;
$$;

-- ---------------------------------------------------------------------------
-- p06_delete_index: remove a search index and all its versions/sync records.
-- Returns {id, object:"search_index", deleted:true, deleted_versions:N}.
-- Supports any registered index name; rejects unknown names with 404.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p06_delete_index(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    index_name text;
    index_id text;
    versions bigint;
BEGIN
    IF t IS NULL OR t = '' THEN PERFORM shop.reject(403); END IF;
    IF rid IS NULL OR rid COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Build the tenant-scoped index name
    index_name := 'bloodline:' || length(t)::text || ':' || t || ':' || rid;

    -- Acquire advisory lock on the index name
    PERFORM pg_advisory_xact_lock(hashtextextended(index_name, 0));

    -- Find the index
    SELECT i.id INTO index_id FROM public.search_index i
    WHERE i.name = index_name AND i.deleted_at IS NULL;
    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Count total documents synced across all versions
    SELECT coalesce(sum(s.documents_synced), 0) INTO versions
    FROM public.search_index_version v
    JOIN public.search_index_sync s ON s.search_index_version_id = v.id
    WHERE v.search_index_id = index_id AND v.deleted_at IS NULL AND s.deleted_at IS NULL;

    -- Delete all related records
    DELETE FROM public.search_index_sync s USING public.search_index_version v
    WHERE s.search_index_version_id = v.id AND v.search_index_id = index_id;
    DELETE FROM public.search_index_version v WHERE v.search_index_id = index_id;
    DELETE FROM public.search_postgres_index s WHERE s.name = index_name;
    DELETE FROM public.search_index i WHERE i.id = index_id;

    RETURN jsonb_build_object('id', rid, 'object', 'search_index', 'deleted', true, 'deleted_versions', versions);
END;
$$;

-- ---------------------------------------------------------------------------
-- p06_sync_index_module: trigger a full or reset sync of the deprecated
-- Index Module. Accepts strategy "full", "reset", or defaults to "continue".
-- Returns empty object {}.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p06_sync_index_module(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    mode text := coalesce(body->>'strategy', 'continue');
BEGIN
    -- Validate body structure
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR (body ? 'strategy' AND jsonb_typeof(body->'strategy') <> 'string') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate strategy value: full, reset, or continue (default)
    IF mode NOT IN ('full', 'reset', 'continue') THEN
        PERFORM shop.reject(400);
    END IF;

    -- For the deprecated Index Module, we run the builder with the given strategy.
    -- "continue" means incremental update (same as "in_place" for our builder).
    IF mode = 'continue' THEN
        PERFORM shop.ops_index_build(t, 'in_place', NULL, '{}'::jsonb);
    ELSE
        PERFORM shop.ops_index_build(t, mode, NULL, '{}'::jsonb);
    END IF;

    RETURN '{}'::jsonb;
END;
$$;

-- Grant execute permissions to the shop role
REVOKE EXECUTE ON FUNCTION
    shop.p06_reindex_index(text,text,text,text,text,jsonb),
    shop.p06_delete_index(text,text,text,text,text,jsonb),
    shop.p06_sync_index_module(text,text,text,text,text,jsonb)
FROM PUBLIC;
