-- The provider plan carries the searchable projection for this demo's built-in
-- products index. Keeping it in the provider record avoids per-index tables.
CREATE FUNCTION shop.ops_index_build(t text, mode text, since_time timestamptz, filters jsonb)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    index_name text := 'bloodline:' || length(t)::text || ':' || t || ':products';
    definition text := md5('products:id,title,unit_price,stock:substring');
    index_id text;
    active integer;
    version_id text;
    projection jsonb;
    prior jsonb;
    changed integer;
    indexed integer;
    last_doc text;
    job text := shop.uid('indexjob_');
    started timestamptz := clock_timestamp();
BEGIN
    IF t IS NULL OR t = '' THEN PERFORM shop.reject(403); END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(index_name, 0));

    SELECT i.id, i.active_version INTO index_id, active
    FROM public.search_index i WHERE i.name = index_name AND i.deleted_at IS NULL;
    IF NOT FOUND THEN
        IF mode IN ('swap', 'in_place') THEN PERFORM shop.reject(404); END IF;
        index_id := shop.uid('sidx_');
        active := 0;
        INSERT INTO public.search_index (id, name) VALUES (index_id, index_name);
    END IF;

    SELECT s.plan->'documents' INTO prior FROM public.search_postgres_index s
    WHERE s.name = index_name;
    prior := coalesce(prior, '{}'::jsonb);

    -- Within one snapshot, retain unselected live documents and remove any
    -- whose source was deleted. Only new or revised payloads count as writes.
    WITH source AS (
        SELECT p.id,
               jsonb_build_object('id', p.id, 'title', p.title,
                   'unit_price', p.unit_price, 'stock', p.stock) AS doc,
               greatest(product.updated_at, price.updated_at, level.updated_at) AS changed_at
        FROM shop.product_rows(t, false, NULL) p
        JOIN public.product product ON product.id = p.internal_id
        JOIN public.price price ON price.id = 'price_' || p.internal_id
        JOIN public.inventory_level level ON level.id = 'ilevel_' || p.internal_id
    ), selected AS (
        SELECT s.id, s.doc AS current_doc, prior->s.id AS prior_doc,
               (since_time IS NULL OR s.changed_at >= since_time)
               AND NOT EXISTS (
                   SELECT FROM jsonb_each(filters) f
                   WHERE NOT EXISTS (
                       SELECT FROM jsonb_array_elements(
                           CASE WHEN jsonb_typeof(f.value) = 'array' THEN f.value
                                ELSE jsonb_build_array(f.value) END
                       ) v(value)
                       WHERE v.value #>> '{}' = s.doc->>f.key
                   )
               ) AS matched
        FROM source s
    ), merged AS (
        SELECT id, CASE WHEN matched THEN current_doc ELSE prior_doc END AS document,
               matched AND (mode = 'reset' OR current_doc IS DISTINCT FROM prior_doc) AS changed
        FROM selected
    )
    SELECT coalesce(jsonb_object_agg(id, document), '{}'::jsonb), count(*),
           count(*) FILTER (WHERE merged.changed), max(id)
    INTO projection, indexed, changed, last_doc
    FROM merged WHERE document IS NOT NULL;

    IF active = 0 OR mode IN ('swap', 'reset') THEN
        active := active + 1;
        version_id := shop.uid('sidxv_');
        INSERT INTO public.search_index_version
            (id, version, provider, physical_name, definition_hash, status, search_index_id)
        VALUES (version_id, active, 'postgres', index_name, definition, 'ready', index_id);
    ELSE
        SELECT v.id INTO STRICT version_id FROM public.search_index_version v
        WHERE v.search_index_id = index_id AND v.version = active AND v.deleted_at IS NULL;
    END IF;

    INSERT INTO public.search_postgres_index (name, table_name, schema_hash, plan, document_count)
    VALUES (index_name, 'product', definition,
        jsonb_build_object('matching', 'substring', 'fields', ARRAY['id','title','unit_price','stock'],
            'documents', projection), indexed)
    ON CONFLICT (name) DO UPDATE SET plan = EXCLUDED.plan,
        document_count = EXCLUDED.document_count, updated_at = clock_timestamp();

    INSERT INTO public.search_index_sync
        (id, job_id, status, filters, last_key, documents_synced, started_at, completed_at, search_index_version_id)
    VALUES (shop.uid('sidxsync_'), job, 'done', filters, last_doc, changed, started, clock_timestamp(), version_id);

    UPDATE public.search_index SET active_version = active, updated_at = clock_timestamp()
    WHERE id = index_id;
    RETURN job;
END;
$$;

CREATE FUNCTION shop.api_indexjobs_reindex(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    mode text := coalesce(body->>'strategy', 'swap');
    since_time timestamptz;
    filters jsonb := coalesce(body->'filters', '{}'::jsonb);
    wanted text;
    held jsonb;
    job text;
BEGIN
    IF rid IS NULL OR rid COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,64}$'
        OR jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['since','filters','strategy'] <> '{}'
        OR (body ? 'strategy' AND jsonb_typeof(body->'strategy') <> 'string')
        OR mode NOT IN ('swap', 'in_place')
        OR jsonb_typeof(filters) <> 'object' THEN
        PERFORM shop.reject(400);
    END IF;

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

    FOR wanted, held IN SELECT key, value FROM jsonb_each(filters) LOOP
        IF wanted NOT IN ('id', 'title', 'unit_price', 'stock') THEN PERFORM shop.reject(400); END IF;
        IF jsonb_typeof(held) = 'array' THEN
            IF EXISTS (SELECT FROM jsonb_array_elements(held) v(value)
                       WHERE jsonb_typeof(v.value) NOT IN ('string', 'number')) THEN
                PERFORM shop.reject(400);
            END IF;
        ELSIF jsonb_typeof(held) NOT IN ('string', 'number') THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    IF rid <> 'products' THEN PERFORM shop.reject(404); END IF;
    job := shop.ops_index_build(t, mode, since_time, filters);
    RETURN jsonb_build_object('job_id', job, 'indexes', jsonb_build_array(rid));
END;
$$;

CREATE FUNCTION shop.api_indexjobs_sync(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE mode text := coalesce(body->>'strategy', 'full');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR (body ? 'strategy' AND jsonb_typeof(body->'strategy') <> 'string')
        OR mode NOT IN ('full', 'reset') THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.ops_index_build(t, mode, NULL, '{}'::jsonb);
    RETURN '{}'::jsonb;
END;
$$;

CREATE FUNCTION shop.api_indexjobs_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    index_name text := 'bloodline:' || length(t)::text || ':' || t || ':products';
    index_id text;
    versions bigint;
BEGIN
    IF t IS NULL OR t = '' THEN PERFORM shop.reject(403); END IF;
    IF rid IS NULL OR rid COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,64}$' THEN PERFORM shop.reject(400); END IF;
    IF rid <> 'products' THEN PERFORM shop.reject(404); END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(index_name, 0));
    SELECT i.id INTO index_id FROM public.search_index i
    WHERE i.name = index_name AND i.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT coalesce(sum(s.documents_synced), 0) INTO versions
    FROM public.search_index_version v
    JOIN public.search_index_sync s ON s.search_index_version_id = v.id
    WHERE v.search_index_id = index_id AND v.deleted_at IS NULL AND s.deleted_at IS NULL;

    DELETE FROM public.search_index_sync s USING public.search_index_version v
    WHERE s.search_index_version_id = v.id AND v.search_index_id = index_id;
    DELETE FROM public.search_index_version v WHERE v.search_index_id = index_id;
    DELETE FROM public.search_postgres_index s WHERE s.name = index_name;
    DELETE FROM public.search_index i WHERE i.id = index_id;
    RETURN jsonb_build_object('id', rid, 'object', 'search_index', 'deleted', true, 'deleted_versions', versions);
END;
$$;

CREATE FUNCTION shop.api_get_search_indexes(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('search_indexes', jsonb_build_array(jsonb_build_object(
        'name', 'products', 'provider', 'postgres', 'documents', count(*),
        'indexed', count(*) FILTER (WHERE btrim(p.title) <> ''))), 'count', 1)
    FROM shop.product_rows(t, false, NULL) p
$$;

CREATE FUNCTION shop.api_get_index_details(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('index', jsonb_build_object(
        'name', 'products', 'provider', 'postgres', 'matching', 'substring', 'documents', count(*),
        'fields', jsonb_build_array(
            jsonb_build_object('name', 'id', 'type', 'string', 'values', count(*)),
            jsonb_build_object('name', 'title', 'type', 'string',
                'values', count(*) FILTER (WHERE btrim(p.title) <> ''),
                'distinct', count(DISTINCT p.title) FILTER (WHERE btrim(p.title) <> '')),
            jsonb_build_object('name', 'unit_price', 'type', 'number',
                'values', count(*) FILTER (WHERE p.unit_price > 0)),
            jsonb_build_object('name', 'stock', 'type', 'number',
                'values', count(*) FILTER (WHERE p.stock > 0)))))
    FROM shop.product_rows(t, false, NULL) p
$$;

GRANT SELECT (id, name, active_version, deleted_at), INSERT (id, name),
    UPDATE (active_version, updated_at), DELETE ON public.search_index TO shop;
GRANT SELECT (id, version, search_index_id, deleted_at), DELETE,
    INSERT (id, version, provider, physical_name, definition_hash, status, search_index_id)
    ON public.search_index_version TO shop;
GRANT SELECT (search_index_version_id, documents_synced, deleted_at), DELETE,
    INSERT (id, job_id, status, filters, last_key, documents_synced, started_at, completed_at, search_index_version_id)
    ON public.search_index_sync TO shop;
GRANT SELECT (name, plan, document_count), INSERT (name, table_name, schema_hash, plan, document_count),
    UPDATE (plan, document_count, updated_at), DELETE ON public.search_postgres_index TO shop;
