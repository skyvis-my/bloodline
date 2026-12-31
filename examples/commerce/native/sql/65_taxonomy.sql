CREATE FUNCTION shop.visible_categories(t text) RETURNS SETOF public.product_category
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT c.* FROM public.product_category c
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
      AND c.is_active AND NOT c.is_internal;
$$;

CREATE FUNCTION shop.taxonomy_rows(t text, kind text, sought_id text)
RETURNS TABLE (id text, label text, external_id text, rank integer, created_at timestamptz, document jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT c.id, c.name, c.external_id, c.rank, c.created_at,
        jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description,
            'rank', c.rank, 'is_active', true, 'is_internal', false, 'handle', c.handle,
            'external_id', c.external_id, 'created_at', c.created_at, 'updated_at', c.updated_at,
            'parent_id', p.id, 'parent_category_id', p.id, 'parent_category',
            CASE WHEN p.id IS NOT NULL THEN jsonb_build_object('id', p.id, 'name', p.name, 'handle', p.handle) END,
            'category_children', coalesce((
                SELECT jsonb_agg(jsonb_build_object('id', child.id, 'name', child.name, 'handle', child.handle)
                    ORDER BY child.rank, child.id)
                FROM shop.visible_categories(t) child WHERE child.parent_category_id = c.id
            ), '[]'::jsonb))
    FROM shop.visible_categories(t) c
    LEFT JOIN shop.visible_categories(t) p ON p.id = c.parent_category_id
    WHERE kind = 'category' AND (sought_id IS NULL OR c.id = sought_id)
    UNION ALL
    SELECT c.id, c.title, c.external_id, 0, c.created_at,
        jsonb_build_object('id', c.id, 'name', c.title, 'title', c.title, 'handle', c.handle,
            'external_id', c.external_id, 'created_at', c.created_at, 'updated_at', c.updated_at,
            'metadata', nullif(c.metadata - 'tenant', '{}'::jsonb))
    FROM public.product_collection c
    WHERE kind = 'collection' AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
      AND (sought_id IS NULL OR c.id = sought_id)
    UNION ALL
    SELECT g.id, g.value, g.external_id, 0, g.created_at,
        jsonb_build_object('id', g.id, 'name', g.value, 'value', g.value,
            'external_id', g.external_id, 'created_at', g.created_at, 'updated_at', g.updated_at,
            'metadata', nullif(g.metadata - 'tenant', '{}'::jsonb))
    FROM public.product_tag g
    WHERE kind = 'tag' AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
      AND (sought_id IS NULL OR g.id = sought_id)
    UNION ALL
    SELECT y.id, y.value, y.external_id, 0, y.created_at,
        jsonb_build_object('id', y.id, 'name', y.value, 'value', y.value,
            'external_id', y.external_id, 'created_at', y.created_at, 'updated_at', y.updated_at,
            'metadata', nullif(y.metadata::jsonb - 'tenant', '{}'::jsonb))
    FROM public.product_type y
    WHERE kind = 'type' AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL
      AND (sought_id IS NULL OR y.id = sought_id);
$$;

CREATE FUNCTION shop.taxonomy_products(t text, kind text, group_id text, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH linked AS (
        SELECT product_id FROM public.product_category_product
        WHERE kind = 'category' AND product_category_id = group_id
        UNION ALL
        SELECT product_id FROM public.product_tags
        WHERE kind = 'tag' AND product_tag_id = group_id
        UNION ALL
        SELECT id FROM public.product WHERE kind = 'collection' AND collection_id = group_id
        UNION ALL
        SELECT id FROM public.product WHERE kind = 'type' AND type_id = group_id
    )
    SELECT coalesce(jsonb_agg(
        (CASE WHEN fields && ARRAY['*products','products.id']
            THEN jsonb_build_object('id', p.metadata->>'external_id') ELSE '{}'::jsonb END) ||
        (CASE WHEN fields && ARRAY['*products','products.title']
            THEN jsonb_build_object('title', p.title) ELSE '{}'::jsonb END) ||
        (CASE WHEN 'products.variants.sku' = ANY(fields) THEN jsonb_build_object('variants', coalesce((
            SELECT jsonb_agg(jsonb_build_object('sku', v.sku) ORDER BY v.id)
            FROM public.product_variant v WHERE v.product_id = p.id AND v.deleted_at IS NULL
        ), '[]'::jsonb)) ELSE '{}'::jsonb END)
        ORDER BY p.metadata->>'external_id', p.id), '[]'::jsonb)
    FROM linked JOIN public.product p ON p.id = linked.product_id
    WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL AND shop.channel_allows(p.id);
$$;

CREATE FUNCTION shop.taxonomy_fields(kind text, selection text) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := string_to_array(selection, ',');
    allowed text[] := ARRAY['id','created_at','updated_at','external_id',
        '*products','products.id','products.title','products.variants.sku'];
BEGIN
    IF selection IS NULL THEN
        RETURN CASE WHEN kind IN ('tag','type') THEN ARRAY['*products'] ELSE ARRAY[]::text[] END;
    END IF;
    allowed := allowed || CASE kind
        WHEN 'category' THEN ARRAY['name','category_children.id','category_children.products.title']
        WHEN 'collection' THEN ARRAY['title','handle']
        ELSE ARRAY['value','metadata'] END;
    IF octet_length(selection) NOT BETWEEN 1 AND 128 OR NOT fields <@ allowed OR
        cardinality(fields) <> (SELECT count(DISTINCT field) FROM unnest(fields) AS f(field)) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN fields;
END;
$$;

CREATE FUNCTION shop.taxonomy_document(t text, kind text, doc jsonb, fields text[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF cardinality(fields) = 0 THEN RETURN doc; END IF;
    SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb) INTO result
    FROM jsonb_each(doc) WHERE key = ANY(fields) OR '*products' = ANY(fields);
    IF fields && ARRAY['*products','products.id','products.title','products.variants.sku'] THEN
        result := result || jsonb_build_object('products', shop.taxonomy_products(t, kind, doc->>'id', fields));
    END IF;
    IF fields && ARRAY['category_children.id','category_children.products.title'] THEN
        result := result || jsonb_build_object('category_children', coalesce((
            SELECT jsonb_agg(
                jsonb_build_object('id', child->>'id') ||
                CASE WHEN 'category_children.products.title' = ANY(fields) THEN jsonb_build_object(
                    'products', shop.taxonomy_products(t, 'category', child->>'id', ARRAY['products.title']))
                    ELSE '{}'::jsonb END ORDER BY position)
            FROM jsonb_array_elements(doc->'category_children') WITH ORDINALITY AS c(child, position)
        ), '[]'::jsonb));
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.taxonomy_get(t text, kind text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := shop.taxonomy_fields(kind, body->>'fields');
    result jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT shop.taxonomy_document(t, kind, row.document, fields) INTO result
    FROM shop.taxonomy_rows(t, kind, rid) row;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object(kind, result) ||
        CASE WHEN kind = 'collection' THEN '{}'::jsonb ELSE jsonb_build_object('product_' || kind, result) END;
END;
$$;

CREATE FUNCTION shop.taxonomy_list(t text, kind text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    requested_limit text := body->>'limit';
    requested_offset text := body->>'offset';
    external text := coalesce(body->>'external_id', body->>'external_id[]');
    term text := body->>'q';
    title text := body->>'title';
    fields text[] := shop.taxonomy_fields(kind, body->>'fields');
    page_limit integer;
    page_offset integer;
    plural text := CASE WHEN kind = 'category' THEN 'categories' ELSE kind || 's' END;
    items jsonb;
    item_count bigint;
BEGIN
    IF (requested_limit IS NOT NULL AND requested_limit !~ '^[0-9]{1,7}$')
       OR (requested_offset IS NOT NULL AND requested_offset !~ '^[0-9]{1,7}$')
       OR (body ?& ARRAY['external_id','external_id[]'])
       OR (title IS NOT NULL AND kind <> 'collection')
       OR EXISTS (SELECT FROM unnest(ARRAY[term, title, external]) AS input(value)
           WHERE octet_length(value) NOT BETWEEN 1 AND 128) THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce(requested_limit::integer, 10);
    page_offset := coalesce(requested_offset::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matches AS (
        SELECT row.*, CASE WHEN kind <> 'category' THEN row.created_at END AS reverse_date
        FROM shop.taxonomy_rows(t, kind, NULL) row
        WHERE (external IS NULL OR row.external_id = external)
          AND (term IS NULL OR strpos(lower(row.label), lower(term)) > 0)
          AND (title IS NULL OR row.label = title)
    ), page AS (
        SELECT * FROM matches ORDER BY rank, reverse_date DESC, id
        LIMIT page_limit OFFSET page_offset
    )
    SELECT coalesce(jsonb_agg(shop.taxonomy_document(t, kind, document, fields)
        ORDER BY rank, reverse_date DESC, id), '[]'::jsonb), (SELECT count(*) FROM matches)
    INTO items, item_count FROM page;

    RETURN jsonb_build_object(plural, items, 'count', item_count, 'limit', page_limit, 'offset', page_offset) ||
        CASE WHEN kind = 'collection' THEN '{}'::jsonb ELSE jsonb_build_object('product_' || plural, items) END;
END;
$$;

CREATE FUNCTION shop.category_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_list(t, 'category', body);
END;
$$;

CREATE FUNCTION shop.category_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_get(t, 'category', rid, body);
END;
$$;

CREATE FUNCTION shop.collection_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_list(t, 'collection', body);
END;
$$;

CREATE FUNCTION shop.collection_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_get(t, 'collection', rid, body);
END;
$$;

CREATE FUNCTION shop.tag_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_list(t, 'tag', body);
END;
$$;

CREATE FUNCTION shop.tag_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_get(t, 'tag', rid, body);
END;
$$;

CREATE FUNCTION shop.type_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_list(t, 'type', body);
END;
$$;

CREATE FUNCTION shop.type_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.taxonomy_get(t, 'type', rid, body);
END;
$$;

INSERT INTO public.product_category (id, name, handle, mpath, is_active, metadata, external_id)
VALUES ('pcat_drinks', 'Drinks', 'drinks', 'pcat_drinks', true, '{"tenant":"demo"}', 'drinks'),
       ('pcat_second_drinks', 'Second drinks', 'second-drinks', 'pcat_second_drinks', true, '{"tenant":"second"}', 'drinks');
INSERT INTO public.product_collection (id, title, handle, metadata, external_id)
VALUES ('pcol_pantry', 'Pantry', 'pantry', '{"tenant":"demo"}', 'pantry'),
       ('pcol_second_pantry', 'Second pantry', 'second-pantry', '{"tenant":"second"}', 'pantry');
INSERT INTO public.product_tag (id, value, metadata, external_id)
VALUES ('ptag_tea', 'Tea', '{"tenant":"demo"}', 'tea'),
       ('ptag_second_tea', 'Second tea', '{"tenant":"second"}', 'tea');
INSERT INTO public.product_type (id, value, metadata, external_id)
VALUES ('ptyp_beverage', 'Beverage', '{"tenant":"demo"}', 'beverage'),
       ('ptyp_second_beverage', 'Second beverage', '{"tenant":"second"}', 'beverage');
