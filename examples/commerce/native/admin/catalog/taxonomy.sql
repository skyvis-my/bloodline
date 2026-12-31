-- The admin category tree includes internal and inactive nodes. Store visibility remains
-- governed by the storefront taxonomy functions.
CREATE FUNCTION shop.admin_taxonomy_category_row(c public.product_category) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', c.id, 'name', c.name, 'description', nullif(c.description, ''),
        'handle', c.handle, 'external_id', c.external_id, 'rank', c.rank,
        'is_active', c.is_active, 'is_internal', c.is_internal,
        'parent_id', c.parent_category_id, 'parent_category_id', c.parent_category_id,
        'created_at', c.created_at, 'updated_at', c.updated_at,
        'metadata', nullif(c.metadata - 'tenant', '{}'::jsonb));
$$;

CREATE FUNCTION shop.admin_taxonomy_category_ancestors(t text, rid text, depth integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_row public.product_category;
    document jsonb;
    ancestor jsonb;
BEGIN
    IF rid IS NULL OR depth = 0 THEN RETURN NULL; END IF;
    SELECT * INTO parent_row FROM public.product_category
    WHERE id = rid AND metadata->>'tenant' = t AND deleted_at IS NULL;
    IF NOT FOUND THEN RETURN NULL; END IF;
    document := shop.admin_taxonomy_category_row(parent_row);
    ancestor := shop.admin_taxonomy_category_ancestors(t, parent_row.parent_category_id, depth - 1);
    RETURN CASE WHEN ancestor IS NULL THEN document
        ELSE document || jsonb_build_object('parent_category', ancestor) END;
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_category_branch(t text, rid text, depth integer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_category_row(c) || CASE WHEN depth = 0 THEN '{}'::jsonb
        ELSE jsonb_build_object('category_children', coalesce((
            SELECT jsonb_agg(shop.admin_taxonomy_category_branch(t, child.id, depth - 1)
                             ORDER BY child.rank, child.id)
            FROM public.product_category child
            WHERE child.metadata->>'tenant' = t AND child.deleted_at IS NULL AND child.parent_category_id = c.id
        ), '[]'::jsonb)) END
    FROM public.product_category c
    WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.admin_taxonomy_category_page(t text, rid text, options jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    -- An empty or blank q is "no search term", so it lists everything instead of matching nothing.
    term text := nullif(btrim(options->>'q'), '');
    handle_filter text := options->>'handle';
    external text := options->>'external_id';
    parent_filter text := options->>'parent_category_id';
    ordering text := coalesce(options->>'order', 'rank');
    sort_key text := ltrim(ordering, '-');
    descending boolean := left(ordering, 1) = '-';
    take_count integer;
    skip_count integer;
    children_depth integer;
    parents_depth integer;
    ids text[];
    item_count bigint;
    document jsonb;
    documents jsonb;
BEGIN
    IF options - ARRAY['q','limit','offset','order','handle','external_id','parent_category_id',
            'is_internal','is_active','include_descendants_tree','include_ancestors_tree'] <> '{}'::jsonb
        OR sort_key NOT IN ('rank','name','handle','created_at','external_id','id')
        OR ordering NOT IN (sort_key, '-' || sort_key)
        OR EXISTS (SELECT FROM jsonb_each_text(options) AS p(key, value)
            WHERE p.value IS NULL OR octet_length(p.value) > 128 OR (p.value = '' AND p.key <> 'q'))
        OR EXISTS (SELECT FROM jsonb_each_text(options) AS p(key, value)
            WHERE p.key IN ('is_internal','is_active','include_descendants_tree','include_ancestors_tree')
              AND p.value NOT IN ('true','false'))
        OR (parent_filter IS NOT NULL AND parent_filter !~ '^[a-z0-9_-]{1,64}$')
        OR EXISTS (SELECT FROM unnest(ARRAY[handle_filter, external]) AS p(value)
            WHERE p.value !~ '^[a-z0-9_-]+$' OR p.value IN ('-', '_'))
        OR (options ? 'limit' AND options->>'limit' !~ '^[0-9]{1,7}$')
        OR (options ? 'offset' AND options->>'offset' !~ '^[0-9]{1,7}$')
    THEN PERFORM shop.reject(400); END IF;
    take_count := coalesce((options->>'limit')::integer, 100);
    skip_count := coalesce((options->>'offset')::integer, 0);
    IF take_count NOT BETWEEN 1 AND 100 OR skip_count NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;
    children_depth := CASE WHEN options->>'include_descendants_tree' = 'true' THEN 32 ELSE 1 END;
    parents_depth := CASE WHEN options->>'include_ancestors_tree' = 'true' THEN 32 ELSE 1 END;

    IF rid IS NULL THEN
        WITH matched AS (
            SELECT c.id, c.rank, c.created_at, CASE sort_key
                WHEN 'name' THEN c.name WHEN 'handle' THEN c.handle
                WHEN 'external_id' THEN c.external_id WHEN 'id' THEN c.id END AS label
            FROM public.product_category c
            WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
              AND (term IS NULL OR strpos(lower(c.name), lower(term)) > 0 OR strpos(c.handle, lower(term)) > 0)
              AND (handle_filter IS NULL OR c.handle = handle_filter)
              AND (external IS NULL OR c.external_id = external)
              AND (parent_filter IS NULL OR c.parent_category_id IS NOT DISTINCT FROM nullif(parent_filter, 'null'))
              AND (NOT options ? 'is_internal' OR c.is_internal = (options->>'is_internal')::boolean)
              AND (NOT options ? 'is_active' OR c.is_active = (options->>'is_active')::boolean)
        ), ordered AS (
            SELECT id, row_number() OVER (ORDER BY
                CASE WHEN sort_key = 'rank' AND NOT descending THEN rank END,
                CASE WHEN sort_key = 'rank' AND descending THEN rank END DESC,
                CASE WHEN sort_key = 'created_at' AND NOT descending THEN created_at END,
                CASE WHEN sort_key = 'created_at' AND descending THEN created_at END DESC,
                CASE WHEN NOT descending THEN label END, CASE WHEN descending THEN label END DESC, id) AS position
            FROM matched
        )
        SELECT coalesce(array_agg(id ORDER BY position), '{}'::text[]), (SELECT count(*) FROM matched)
        INTO ids, item_count FROM ordered WHERE position > skip_count AND position <= skip_count + take_count;
    ELSE
        IF NOT EXISTS (SELECT FROM public.product_category c
                WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL) THEN
            PERFORM shop.reject(404);
        END IF;
        ids := ARRAY[rid];
    END IF;

    -- Count each walk before assembling it to bound JSON work, including when roots overlap.
    IF EXISTS (
        WITH RECURSIVE down(id, depth) AS (
            SELECT unnest(ids), 0
            UNION ALL
            SELECT c.id, down.depth + 1 FROM down JOIN public.product_category c ON c.parent_category_id = down.id
            WHERE down.depth < children_depth AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        )
        SELECT FROM down WHERE depth > 0 OFFSET 256
    ) OR EXISTS (
        WITH RECURSIVE up(id, depth) AS (
            SELECT c.parent_category_id, 0 FROM public.product_category c
            WHERE c.id = ANY(ids) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
            UNION ALL
            SELECT c.parent_category_id, up.depth + 1 FROM up JOIN public.product_category c ON c.id = up.id
            WHERE up.depth < parents_depth - 1 AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        )
        SELECT FROM up WHERE id IS NOT NULL OFFSET 256
    ) THEN PERFORM shop.reject(400); END IF;

    SELECT coalesce(jsonb_agg(shop.admin_taxonomy_category_branch(t, c.id, children_depth) ||
        CASE WHEN p.ancestor IS NULL THEN '{}'::jsonb
            ELSE jsonb_build_object('parent_category', p.ancestor) END ORDER BY wanted.position), '[]'::jsonb)
    INTO documents
    FROM unnest(ids) WITH ORDINALITY AS wanted(id, position)
    JOIN public.product_category c USING (id)
    CROSS JOIN LATERAL (SELECT shop.admin_taxonomy_category_ancestors(t, c.parent_category_id, parents_depth) AS ancestor) p
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
    IF rid IS NULL THEN
        RETURN jsonb_build_object('product_categories', documents, 'count', item_count, 'limit', take_count, 'offset', skip_count);
    END IF;
    document := documents->0;
    RETURN jsonb_build_object('product_category', document, 'category', document);
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_reindex(t text, parent text, apart text, requested_rank integer)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    sibling_count integer;
    placement integer;
BEGIN
    SELECT count(*) INTO sibling_count FROM public.product_category c
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
      AND c.parent_category_id IS NOT DISTINCT FROM parent AND c.id <> apart;
    IF sibling_count > 256 THEN PERFORM shop.reject(400); END IF;
    placement := least(coalesce(requested_rank, sibling_count), sibling_count);
    WITH slots AS (
        SELECT c.id, row_number() OVER (ORDER BY c.rank, c.id)::integer - 1 AS position
        FROM public.product_category c WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND c.parent_category_id IS NOT DISTINCT FROM parent AND c.id <> apart
    )
    UPDATE public.product_category c
    SET rank = slots.position + CASE WHEN requested_rank IS NOT NULL AND slots.position >= placement THEN 1 ELSE 0 END
    FROM slots WHERE c.id = slots.id
      AND c.rank <> slots.position + CASE WHEN requested_rank IS NOT NULL AND slots.position >= placement THEN 1 ELSE 0 END;
    RETURN placement;
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_category_write(t text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    live public.product_category;
    parent_row public.product_category;
    name_value text := body->>'name';
    parent text := nullif(coalesce(body->>'parent_category_id', body->>'parent_id'), '');
    placement integer;
    asked_rank integer;
    next_path text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
        OR body - ARRAY['name','description','handle','parent_category_id','parent_id','rank',
                        'is_active','is_internal','external_id','metadata'] <> '{}'::jsonb
        OR (rid IS NULL AND name_value IS NULL) OR body ?& ARRAY['parent_category_id','parent_id']
        OR EXISTS (SELECT FROM jsonb_each(body) AS p(key, value)
            WHERE p.key IN ('name','description','handle','external_id','parent_category_id','parent_id')
            AND jsonb_typeof(p.value) <> 'string')
        OR EXISTS (SELECT FROM unnest(ARRAY[name_value, body->>'handle', body->>'external_id']) AS p(value)
            WHERE value !~ '[^[:space:]]' OR octet_length(value) > 128)
        OR octet_length(body->>'description') > 1024
        OR (body ? 'parent_category_id' AND coalesce(parent, '') !~ '^[a-z0-9_-]{1,64}$')
        OR (parent IS NOT NULL AND parent !~ '^[a-z0-9_-]{1,64}$')
        OR EXISTS (SELECT FROM unnest(ARRAY[body->>'handle', body->>'external_id']) AS p(value)
            WHERE p.value !~ '^[a-z0-9_-]+$' OR p.value IN ('-', '_'))
        OR EXISTS (SELECT FROM jsonb_each(body) AS p(key, value) WHERE p.key IN ('is_active','is_internal')
            AND jsonb_typeof(p.value) <> 'boolean')
        OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') <> 'object')
        OR (body ? 'rank' AND (jsonb_typeof(body->'rank') <> 'number' OR body->>'rank' !~ '^[0-9]{1,10}$'))
    THEN PERFORM shop.reject(400); END IF;
    IF body ? 'rank' THEN
        IF (body->>'rank')::bigint > 1000000000 THEN PERFORM shop.reject(400); END IF;
        asked_rank := (body->>'rank')::integer;
    END IF;

    -- One tree mutation per tenant keeps cycle checks, sibling ranks and paths consistent.
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.admin_taxonomy', t, 'category')::text, 0));
    IF rid IS NOT NULL THEN
        SELECT * INTO live FROM public.product_category c
        WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF NOT (body ?| ARRAY['parent_category_id','parent_id']) THEN parent := live.parent_category_id; END IF;
    END IF;
    IF parent IS NOT NULL THEN
        SELECT * INTO parent_row FROM public.product_category c
        WHERE c.id = parent AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF EXISTS (
            WITH RECURSIVE ancestors(id, next_parent) AS (
                SELECT parent_row.id, parent_row.parent_category_id
                UNION
                SELECT c.id, c.parent_category_id FROM ancestors a
                JOIN public.product_category c ON c.id = a.next_parent
                WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
            ) SELECT FROM ancestors WHERE id = rid
        ) THEN PERFORM shop.reject(409); END IF;
    END IF;
    IF EXISTS (SELECT FROM public.product_category c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND c.name = name_value AND c.id IS DISTINCT FROM rid
    ) THEN PERFORM shop.reject(409); END IF;

    IF rid IS NULL THEN
        rid := shop.uid('pcat_');
        placement := shop.admin_taxonomy_reindex(t, parent, rid, asked_rank);
        INSERT INTO public.product_category (id, name, description, handle, mpath, parent_category_id,
            rank, is_active, is_internal, metadata, external_id)
        VALUES (rid, name_value, coalesce(body->>'description', ''),
            coalesce(body->>'handle', lower(regexp_replace(btrim(name_value), '[[:space:]]+', '-', 'g'))),
            concat_ws('.', parent_row.mpath, rid), parent, placement, coalesce((body->>'is_active')::boolean, false),
            coalesce((body->>'is_internal')::boolean, false),
            coalesce(body->'metadata', '{}'::jsonb) || jsonb_build_object('tenant', t), body->>'external_id');
    ELSE
        placement := live.rank;
        IF parent IS DISTINCT FROM live.parent_category_id OR asked_rank IS NOT NULL THEN
            IF asked_rank IS NULL THEN
                SELECT count(*) INTO asked_rank FROM public.product_category c
                WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND c.parent_category_id IS NOT DISTINCT FROM parent;
            END IF;
            placement := shop.admin_taxonomy_reindex(t, parent, rid, asked_rank);
        END IF;
        next_path := CASE WHEN parent IS DISTINCT FROM live.parent_category_id
            THEN concat_ws('.', parent_row.mpath, rid) ELSE live.mpath END;
        UPDATE public.product_category c SET name = coalesce(name_value, c.name),
            description = coalesce(body->>'description', c.description), handle = coalesce(body->>'handle', c.handle),
            parent_category_id = parent, rank = placement, mpath = next_path,
            is_active = coalesce((body->>'is_active')::boolean, c.is_active),
            is_internal = coalesce((body->>'is_internal')::boolean, c.is_internal),
            metadata = CASE WHEN body ? 'metadata' THEN body->'metadata' || jsonb_build_object('tenant', t) ELSE c.metadata END,
            external_id = coalesce(body->>'external_id', c.external_id), updated_at = statement_timestamp()
        WHERE c.id = rid;
        IF parent IS DISTINCT FROM live.parent_category_id THEN
            WITH RECURSIVE branch(id, path) AS (
                SELECT rid, next_path
                UNION ALL
                SELECT c.id, branch.path || '.' || c.id FROM branch
                JOIN public.product_category c ON c.parent_category_id = branch.id
                WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
            )
            UPDATE public.product_category c SET mpath = branch.path, updated_at = statement_timestamp()
            FROM branch WHERE c.id = branch.id AND c.id <> rid;
            PERFORM shop.admin_taxonomy_reindex(t, live.parent_category_id, rid, NULL);
        END IF;
    END IF;
    RETURN shop.admin_taxonomy_category_page(t, rid, '{}'::jsonb);
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409); RETURN NULL;
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_document(t text, kind text, document jsonb, fields text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := document - 'name';
    selection text[] := string_to_array(fields, ',');
BEGIN
    IF kind = 'type' AND jsonb_typeof(result->'metadata') = 'object' THEN
        result := jsonb_set(result, '{metadata}',
            coalesce(nullif((result->'metadata') - '_shop_description', '{}'::jsonb), 'null'::jsonb));
    END IF;
    IF fields IS NULL THEN RETURN result; END IF;
    IF kind = 'collection' AND fields = '*products' THEN
        RETURN result || jsonb_build_object('products', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', p.metadata->>'external_id', 'title', p.title,
                'collection_id', p.collection_id) ORDER BY p.metadata->>'external_id', p.id)
            FROM public.product p
            WHERE p.collection_id = document->>'id' AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        ), '[]'::jsonb));
    END IF;
    SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb) INTO result
    FROM jsonb_each(result) WHERE key = ANY(selection);
    RETURN result;
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_detail(t text, kind text, rid text, options jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    selected text := options->>'fields';
    result jsonb;
BEGIN
    IF kind = 'collection' AND (options - 'fields' <> '{}'::jsonb OR
        (options ? 'fields' AND selected IS DISTINCT FROM '*products')) THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT shop.admin_taxonomy_document(t, kind, entry.document, CASE WHEN kind = 'collection' THEN selected END)
    INTO result FROM shop.taxonomy_rows(t, kind, rid) entry;
    IF NOT FOUND THEN
        IF kind = 'collection' THEN RETURN '{}'::jsonb; END IF;
        PERFORM shop.reject(404);
    END IF;
    RETURN jsonb_build_object(CASE WHEN kind = 'collection' THEN kind ELSE 'product_' || kind END, result);
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_page(t text, kind text, options jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    selected text := options->>'fields';
    selection text[] := string_to_array(selected, ',');
    external jsonb := coalesce(options->'external_id', options->'external_id[]');
    -- An empty or blank q is "no search term", so it lists everything instead of matching nothing.
    term text := nullif(btrim(options->>'q'), '');
    title_filter text := options->>'title';
    allowed text[] := ARRAY['q','limit','offset','external_id','external_id[]'] ||
        CASE WHEN kind = 'collection' THEN ARRAY['title'] ELSE ARRAY['fields'] END;
    take_count integer;
    skip_count integer;
    item_count bigint;
    documents jsonb;
BEGIN
    IF options - allowed <> '{}'::jsonb OR options ?& ARRAY['external_id','external_id[]']
        OR EXISTS (SELECT FROM jsonb_each_text(options) AS p(key, value)
            WHERE p.value IS NULL OR octet_length(p.value) > 128 OR (p.value = '' AND p.key <> 'q'))
        OR (options ? 'limit' AND options->>'limit' !~ '^[0-9]{1,7}$')
        OR (options ? 'offset' AND options->>'offset' !~ '^[0-9]{1,7}$')
        OR (selected IS NOT NULL AND (
            NOT selection <@ ARRAY['id','value','external_id','created_at','updated_at','metadata']
            OR cardinality(selection) <> (SELECT count(DISTINCT field) FROM unnest(selection) AS f(field))))
    THEN PERFORM shop.reject(400); END IF;
    take_count := coalesce((options->>'limit')::integer, CASE WHEN kind = 'tag' THEN 20 ELSE 10 END);
    skip_count := coalesce((options->>'offset')::integer, 0);
    IF take_count NOT BETWEEN 1 AND 100 OR skip_count NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matches AS (
        SELECT * FROM shop.taxonomy_rows(t, kind, NULL) entry
        WHERE (external IS NULL OR external ? entry.external_id)
          AND (term IS NULL OR strpos(lower(entry.label), lower(term)) > 0)
          AND (title_filter IS NULL OR entry.label = title_filter)
    ), page AS (
        SELECT * FROM matches ORDER BY created_at DESC, id LIMIT take_count OFFSET skip_count
    )
    SELECT coalesce(jsonb_agg(shop.admin_taxonomy_document(t, kind, document, selected)
        ORDER BY created_at DESC, id), '[]'::jsonb), (SELECT count(*) FROM matches)
    INTO documents, item_count FROM page;
    RETURN jsonb_build_object(CASE WHEN kind = 'collection' THEN 'collections' ELSE 'product_' || kind || 's' END,
        documents, 'count', item_count, 'limit', take_count, 'offset', skip_count);
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_write(t text, kind text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    label_key text := CASE WHEN kind = 'collection' THEN 'title' ELSE 'value' END;
    label text := coalesce(body->>label_key, body->>'name');
    handle_value text := body->>'handle';
    external text := body->>'external_id';
    description text := body->>'description';
    options jsonb := '{}'::jsonb;
    allowed text[] := CASE WHEN body ? 'name' THEN
            CASE WHEN kind = 'type' THEN ARRAY['name','description'] ELSE ARRAY['name'] END
        WHEN kind = 'collection' THEN ARRAY['title','handle','external_id'] ELSE ARRAY['value','external_id'] END;
    tenant_metadata jsonb := jsonb_build_object('tenant', t);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR label IS NULL
        OR body - allowed <> '{}'::jsonb OR label !~ '[^[:space:]]' OR octet_length(label) > 128
        OR EXISTS (SELECT FROM jsonb_each(body) AS p(key, value) WHERE jsonb_typeof(p.value) <> 'string')
        OR EXISTS (SELECT FROM unnest(ARRAY[handle_value, external]) AS p(value)
            WHERE value !~ '[^[:space:]]' OR octet_length(value) > 128)
        OR octet_length(description) > 1024
        OR (kind = 'type' AND body ? 'name' AND description IS NULL)
    THEN PERFORM shop.reject(400); END IF;
    IF kind = 'collection' AND rid IS NOT NULL THEN
        options := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    END IF;

    IF kind = 'collection' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.admin_taxonomy', t, kind)::text, 0));
        IF EXISTS (SELECT FROM public.product_collection c
                WHERE c.metadata->>'tenant' = t AND c.title = label AND c.deleted_at IS NULL AND c.id IS DISTINCT FROM rid)
        THEN PERFORM shop.reject(409); END IF;
        IF rid IS NULL THEN
            rid := shop.uid('pcol_');
            INSERT INTO public.product_collection (id, title, handle, metadata, external_id)
            VALUES (rid, label, coalesce(handle_value, lower(regexp_replace(btrim(label), '[[:space:]]+', '-', 'g'))),
                tenant_metadata, external);
        ELSE
            UPDATE public.product_collection c SET title = label, handle = coalesce(handle_value, c.handle),
                external_id = coalesce(external, c.external_id), updated_at = statement_timestamp()
            WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        END IF;
    ELSIF kind = 'tag' THEN
        IF rid IS NULL THEN
            rid := shop.uid('ptag_');
            INSERT INTO public.product_tag (id, value, metadata, external_id) VALUES (rid, label, tenant_metadata, external);
        ELSE
            UPDATE public.product_tag g SET value = label, external_id = coalesce(external, g.external_id),
                updated_at = statement_timestamp()
            WHERE g.id = rid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        END IF;
    ELSE
        IF rid IS NULL THEN
            rid := shop.uid('ptyp_');
            INSERT INTO public.product_type (id, value, metadata, external_id)
            VALUES (rid, label, tenant_metadata || jsonb_strip_nulls(jsonb_build_object('_shop_description', nullif(description, ''))), external);
        ELSE
            UPDATE public.product_type y SET value = label, external_id = coalesce(external, y.external_id),
                updated_at = statement_timestamp(),
                metadata = CASE WHEN description IS NULL THEN y.metadata::jsonb
                    ELSE (y.metadata::jsonb - '_shop_description') ||
                        jsonb_strip_nulls(jsonb_build_object('_shop_description', nullif(description, ''))) END
            WHERE y.id = rid AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        END IF;
    END IF;
    RETURN shop.admin_taxonomy_detail(t, kind, rid, options);
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409); RETURN NULL;
END;
$$;

CREATE FUNCTION shop.admin_taxonomy_remove(t text, kind text, rid text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent text;
BEGIN
    IF kind = 'category' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.admin_taxonomy', t, 'category')::text, 0));
        SELECT c.parent_category_id INTO parent FROM public.product_category c
        WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF EXISTS (SELECT FROM public.product_category c
            WHERE c.parent_category_id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL)
        THEN PERFORM shop.reject(409); END IF;
        DELETE FROM public.product_category_product link USING public.product p
        WHERE link.product_category_id = rid AND link.product_id = p.id AND p.metadata->>'tenant' = t;
        UPDATE public.product_category SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE id = rid;
        PERFORM shop.admin_taxonomy_reindex(t, parent, rid, NULL);
    ELSIF kind = 'collection' THEN
        PERFORM FROM public.product_collection c
        WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF EXISTS (SELECT FROM public.product p
            WHERE p.collection_id = rid AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL)
        THEN PERFORM shop.reject(409); END IF;
        UPDATE public.product_collection SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE id = rid;
    ELSIF kind = 'tag' THEN
        PERFORM FROM public.product_tag g
        WHERE g.id = rid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        DELETE FROM public.product_tags link USING public.product p
        WHERE link.product_tag_id = rid AND link.product_id = p.id AND p.metadata->>'tenant' = t;
        UPDATE public.product_tag SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE id = rid;
    ELSE
        PERFORM FROM public.product_type y
        WHERE y.id = rid AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        UPDATE public.product p SET type_id = NULL, updated_at = statement_timestamp()
        WHERE p.type_id = rid AND p.metadata->>'tenant' = t;
        UPDATE public.product_type SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE id = rid;
    END IF;
    RETURN jsonb_build_object('id', rid, 'object', CASE WHEN kind = 'collection' THEN kind ELSE 'product_' || kind END,
        'deleted', true);
END;
$$;

GRANT INSERT (id, name, description, handle, mpath, parent_category_id, rank, is_active, is_internal, metadata, external_id),
    UPDATE (name, description, handle, mpath, parent_category_id, rank, is_active, is_internal, metadata,
            external_id, updated_at, deleted_at) ON public.product_category TO shop;
GRANT INSERT (id, title, handle, metadata, external_id),
    UPDATE (title, handle, external_id, updated_at, deleted_at) ON public.product_collection TO shop;
GRANT INSERT (id, value, metadata, external_id),
    UPDATE (value, external_id, updated_at, deleted_at) ON public.product_tag TO shop;
GRANT INSERT (id, value, metadata, external_id),
    UPDATE (value, metadata, external_id, updated_at, deleted_at) ON public.product_type TO shop;
GRANT DELETE ON public.product_tags, public.product_category_product TO shop;
GRANT UPDATE (type_id, updated_at) ON public.product TO shop;

CREATE FUNCTION shop.api_taxonomy_createcollection(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_write(t, 'collection', NULL, body);
$$;

CREATE FUNCTION shop.api_get_collections(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_page(t, 'collection', body);
$$;

CREATE FUNCTION shop.api_get_collections_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_detail(t, 'collection', rid, body);
$$;

CREATE FUNCTION shop.api_post_collections_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_write(t, 'collection', rid, body);
$$;

CREATE FUNCTION shop.api_delete_collections_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_remove(t, 'collection', rid);
$$;

CREATE FUNCTION shop.api_taxonomy_createcategory(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_category_write(t, NULL, body);
$$;

CREATE FUNCTION shop.api_get_product_categories(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_category_page(t, NULL, body);
$$;

CREATE FUNCTION shop.api_get_product_categories_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_category_page(t, rid, body);
$$;

CREATE FUNCTION shop.api_post_product_categories_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_category_write(t, rid, body);
$$;

CREATE FUNCTION shop.api_delete_product_categories_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_remove(t, 'category', rid);
$$;

CREATE FUNCTION shop.api_taxonomy_createtag(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_write(t, 'tag', NULL, body);
$$;

CREATE FUNCTION shop.api_get_product_tags(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_page(t, 'tag', body);
$$;

CREATE FUNCTION shop.api_get_product_tags_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_detail(t, 'tag', rid, body);
$$;

CREATE FUNCTION shop.api_post_product_tags_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_write(t, 'tag', rid, body);
$$;

CREATE FUNCTION shop.api_delete_product_tags_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_remove(t, 'tag', rid);
$$;

CREATE FUNCTION shop.api_taxonomy_createtype(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_write(t, 'type', NULL, body);
$$;

CREATE FUNCTION shop.api_get_product_types(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_page(t, 'type', body);
$$;

CREATE FUNCTION shop.api_get_product_types_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_detail(t, 'type', rid, body);
$$;

CREATE FUNCTION shop.api_post_product_types_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_write(t, 'type', rid, body);
$$;

CREATE FUNCTION shop.api_delete_product_types_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_taxonomy_remove(t, 'type', rid);
$$;
