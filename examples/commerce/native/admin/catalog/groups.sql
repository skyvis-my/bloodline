CREATE FUNCTION shop.catalog_groups_ids(items jsonb, ceiling integer, strict_id boolean)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    ids text[];
BEGIN
    IF jsonb_typeof(items) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(items) > ceiling OR EXISTS (
        SELECT FROM jsonb_array_elements(items) AS entries(item)
        WHERE jsonb_typeof(item) IS DISTINCT FROM 'string'
           OR (item #>> '{}') COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
           OR (strict_id AND (item #>> '{}') IN ('-', '_'))
    ) THEN PERFORM shop.reject(400); END IF;

    SELECT ARRAY(SELECT jsonb_array_elements_text(items)) INTO ids;
    IF cardinality(ids) <> (SELECT count(DISTINCT id) FROM unnest(ids) AS names(id)) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN ids;
END;
$$;

CREATE FUNCTION shop.catalog_groups_change(t text, kind text, group_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    added text[];
    removed text[];
    selected text[];
    product_ids text[];
    document jsonb;
    products jsonb;
    request_query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    expanded boolean := request_query <> '{}'::jsonb;
BEGIN
    IF group_id IS NULL OR group_id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['add', 'remove'] <> '{}'::jsonb
       OR (expanded AND (kind <> 'collection' OR request_query <> '{"fields":"*products"}'::jsonb))
       OR (kind = 'category' AND NOT body ?& ARRAY['add', 'remove']) THEN
        PERFORM shop.reject(400);
    END IF;
    added := shop.catalog_groups_ids(coalesce(body->'add', '[]'::jsonb), 256, false);
    removed := shop.catalog_groups_ids(coalesce(body->'remove', '[]'::jsonb), 256, false);
    selected := added || removed;
    IF cardinality(selected) = 0 OR added && removed THEN PERFORM shop.reject(400); END IF;

    IF kind = 'collection' THEN
        SELECT jsonb_build_object('id', c.id, 'title', c.title, 'name', c.title,
            'handle', c.handle, 'external_id', c.external_id, 'created_at', c.created_at,
            'updated_at', c.updated_at, 'metadata', nullif(c.metadata - 'tenant', '{}'::jsonb))
        INTO document
        FROM public.product_collection c
        WHERE c.id = group_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        FOR UPDATE;
    ELSE
        SELECT jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description,
            'parent_id', c.parent_category_id, 'rank', c.rank, 'is_active', c.is_active,
            'created_at', c.created_at)
        INTO document
        FROM public.product_category c
        WHERE c.id = group_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        FOR UPDATE;
    END IF;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT ARRAY(
        SELECT p.id FROM unnest(selected) AS wanted(external)
        JOIN public.product p ON p.id = shop.pid(t, wanted.external)
        WHERE p.metadata->>'tenant' = t AND p.metadata->>'external_id' = wanted.external
          AND p.deleted_at IS NULL
        ORDER BY p.id FOR UPDATE OF p
    ) INTO product_ids;
    IF cardinality(product_ids) <> cardinality(selected) THEN PERFORM shop.reject(404); END IF;

    IF kind = 'collection' THEN
        UPDATE public.product p
        SET collection_id = CASE WHEN p.metadata->>'external_id' = ANY(added) THEN group_id ELSE NULL END,
            updated_at = now()
        WHERE p.id = ANY(product_ids)
          AND ((p.metadata->>'external_id' = ANY(added) AND p.collection_id IS DISTINCT FROM group_id)
               OR (p.metadata->>'external_id' = ANY(removed) AND p.collection_id = group_id));
    ELSE
        DELETE FROM public.product_category_product link
        USING public.product p
        WHERE link.product_category_id = group_id AND link.product_id = p.id
          AND p.id = ANY(product_ids) AND p.metadata->>'external_id' = ANY(removed);

        INSERT INTO public.product_category_product (product_id, product_category_id)
        SELECT p.id, group_id
        FROM public.product p
        WHERE p.id = ANY(product_ids) AND p.metadata->>'external_id' = ANY(added)
        ON CONFLICT DO NOTHING;
    END IF;

    SELECT coalesce(jsonb_agg(CASE WHEN expanded THEN
        jsonb_build_object('id', member.external, 'title', member.title, 'collection_id', group_id)
        ELSE to_jsonb(member.external) END ORDER BY member.external), '[]'::jsonb)
    INTO products
    FROM (
        SELECT p.metadata->>'external_id' AS external, p.title
        FROM public.product p
        WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL
          AND CASE WHEN kind = 'collection' THEN p.collection_id = group_id ELSE EXISTS (
              SELECT FROM public.product_category_product link
              WHERE link.product_id = p.id AND link.product_category_id = group_id
          ) END
        LIMIT 513
    ) member;
    IF jsonb_array_length(products) > 512 THEN PERFORM shop.reject(400); END IF;

    RETURN jsonb_build_object(kind, document || jsonb_build_object('products', products));
END;
$$;

CREATE FUNCTION shop.api_productgroups_collection_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_groups_change(t, 'collection', rid, body);
$$;

CREATE FUNCTION shop.api_productgroups_category_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_groups_change(t, 'category', rid, body);
$$;

CREATE FUNCTION shop.api_get_products_one_taxonomy(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('catalog_links', jsonb_build_object(
        'product_id', rid,
        'categories', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', c.id, 'tenant', t, 'kind', 'category',
                'name', c.name, 'description', c.description, 'parent_id', parent.id, 'rank', c.rank,
                'is_active', c.is_active, 'created_at', c.created_at) ORDER BY c.rank, c.id)
            FROM public.product_category_product link
            JOIN public.product_category c ON c.id = link.product_category_id
                AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
            LEFT JOIN public.product_category parent ON parent.id = c.parent_category_id
                AND parent.metadata->>'tenant' = t AND parent.deleted_at IS NULL
            WHERE link.product_id = p.id
        ), '[]'::jsonb),
        'collections', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', c.id, 'tenant', t, 'kind', 'collection',
                'name', c.title, 'description', null, 'parent_id', null, 'rank', 0,
                'is_active', true, 'created_at', c.created_at, 'handle', c.handle,
                'external_id', c.external_id, 'updated_at', c.updated_at))
            FROM public.product_collection c
            WHERE c.id = p.collection_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        ), '[]'::jsonb),
        'tags', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', g.id, 'tenant', t, 'kind', 'tag',
                'name', g.value, 'description', null, 'parent_id', null, 'rank', 0,
                'is_active', true, 'created_at', g.created_at, 'updated_at', g.updated_at, 'value', g.value) ORDER BY g.created_at,g.id)
            FROM public.product_tags link
            JOIN public.product_tag g ON g.id = link.product_tag_id
                AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
            WHERE link.product_id = p.id
        ), '[]'::jsonb),
        'types', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', y.id, 'tenant', t, 'kind', 'type',
                'name', y.value, 'description', y.metadata->>'description', 'parent_id', null,
                'rank', 0, 'is_active', true, 'created_at', y.created_at, 'updated_at', y.updated_at, 'value', y.value))
            FROM public.product_type y
            WHERE y.id = p.type_id AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL
        ), '[]'::jsonb)
    )) INTO result
    FROM public.product p
    WHERE p.id = shop.pid(t, rid) AND p.metadata->>'external_id' = rid
      AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_post_products_one_taxonomy(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    categories text[];
    collections text[];
    tags text[];
    types text[];
    locked text[];
    item_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['categories', 'collections', 'tags', 'types'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    categories := shop.catalog_groups_ids(body->'categories', 128, true);
    collections := shop.catalog_groups_ids(body->'collections', 1, true);
    tags := shop.catalog_groups_ids(body->'tags', 128, true);
    types := shop.catalog_groups_ids(body->'types', 1, true);

    SELECT ARRAY(SELECT c.id FROM public.product_collection c
        WHERE c.id = ANY(collections) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        ORDER BY c.id FOR KEY SHARE) INTO locked;
    IF cardinality(locked) <> cardinality(collections) THEN PERFORM shop.reject(404); END IF;

    SELECT ARRAY(SELECT c.id FROM public.product_category c
        WHERE c.id = ANY(categories) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        ORDER BY c.id FOR KEY SHARE) INTO locked;
    IF cardinality(locked) <> cardinality(categories) THEN PERFORM shop.reject(404); END IF;

    SELECT ARRAY(SELECT g.id FROM public.product_tag g
        WHERE g.id = ANY(tags) AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
        ORDER BY g.id FOR KEY SHARE) INTO locked;
    IF cardinality(locked) <> cardinality(tags) THEN PERFORM shop.reject(404); END IF;

    SELECT ARRAY(SELECT y.id FROM public.product_type y
        WHERE y.id = ANY(types) AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL
        ORDER BY y.id FOR KEY SHARE) INTO locked;
    IF cardinality(locked) <> cardinality(types) THEN PERFORM shop.reject(404); END IF;

    SELECT p.id INTO item_id FROM public.product p
    WHERE p.id = shop.pid(t, rid) AND p.metadata->>'external_id' = rid
      AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    UPDATE public.product SET collection_id = collections[1], type_id = types[1], updated_at = now()
    WHERE id = item_id AND (collection_id IS DISTINCT FROM collections[1] OR type_id IS DISTINCT FROM types[1]);

    DELETE FROM public.product_category_product link
    WHERE link.product_id = item_id AND NOT link.product_category_id = ANY(categories);
    INSERT INTO public.product_category_product (product_id, product_category_id)
    SELECT item_id, category FROM unnest(categories) AS entries(category)
    ON CONFLICT DO NOTHING;

    DELETE FROM public.product_tags link
    WHERE link.product_id = item_id AND NOT link.product_tag_id = ANY(tags);
    INSERT INTO public.product_tags (product_id, product_tag_id)
    SELECT item_id, tag FROM unnest(tags) AS entries(tag)
    ON CONFLICT DO NOTHING;

    RETURN shop.api_get_products_one_taxonomy(t, who, rid, sub_id, third_id, '{}'::jsonb);
END;
$$;

GRANT UPDATE (collection_id, type_id, updated_at) ON public.product TO shop;
GRANT UPDATE (updated_at) ON public.product_category, public.product_collection,
    public.product_tag, public.product_type TO shop;
GRANT INSERT, DELETE ON public.product_category_product, public.product_tags TO shop;
