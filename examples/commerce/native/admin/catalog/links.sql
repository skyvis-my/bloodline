GRANT UPDATE (updated_at) ON public.product, public.inventory_item TO shop;
GRANT SELECT, INSERT ON public.product_variant_product_image TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.product_variant_product_image TO shop;
GRANT UPDATE (required_quantity, deleted_at, updated_at) ON public.product_variant_inventory_item TO shop;

CREATE FUNCTION shop.catalog_link_handle(handle text, image_handle boolean DEFAULT false) RETURNS boolean
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(handle COLLATE "C" ~ '^[a-z0-9_-]{1,64}$'
        AND handle NOT IN ('-', '_')
        AND (NOT image_handle OR handle COLLATE "C" ~ '^[a-z0-9]'), false);
$$;

CREATE FUNCTION shop.catalog_link_product(t text, rid text) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE product_key text;
BEGIN
    SELECT p.id INTO product_key FROM public.product p
    WHERE p.id = shop.pid(t, rid) AND p.metadata->>'tenant' = t
      AND p.metadata->>'external_id' = rid AND p.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN product_key;
END;
$$;

CREATE FUNCTION shop.catalog_link_variant(product_key text, handle text) RETURNS public.product_variant
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE found_variant public.product_variant;
BEGIN
    SELECT v.* INTO found_variant FROM public.product_variant v
    WHERE v.product_id = product_key AND v.deleted_at IS NULL
      -- The synthetic variant is the backing record for product-level checkout.
      AND v.metadata->>'external_id' = handle;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN found_variant;
END;
$$;

CREATE FUNCTION shop.catalog_link_image(t text, product_key text, handle text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE image_key text;
BEGIN
    SELECT i.id INTO image_key FROM public.image i
    WHERE i.id = shop.pid(t, handle) AND i.product_id = product_key AND i.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN image_key;
END;
$$;

CREATE FUNCTION shop.catalog_image_links(t text, rid text, child text, body jsonb, from_image boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    product_key text;
    variant_key text;
    image_key text;
    handle text;
    adding jsonb := coalesce(body->'add','[]');
    removing jsonb := coalesce(body->'remove','[]');
    changed_add text[] := ARRAY[]::text[];
    changed_remove text[] := ARRAY[]::text[];
    linked_count bigint;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF NOT shop.catalog_link_handle(rid, true) OR NOT shop.catalog_link_handle(child, true)
        OR body - ARRAY['add', 'remove'] <> '{}'::jsonb
        OR jsonb_typeof(adding) IS DISTINCT FROM 'array'
        OR jsonb_typeof(removing) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(adding) > 32 OR jsonb_array_length(removing) > 32
        OR jsonb_array_length(adding || removing) = 0
        OR EXISTS (SELECT FROM jsonb_array_elements(adding || removing) AS x(value)
                   WHERE jsonb_typeof(x.value) <> 'string' OR NOT shop.catalog_link_handle(x.value #>> '{}', true))
        OR EXISTS (SELECT FROM jsonb_array_elements(adding || removing) AS x(value)
                   GROUP BY x.value HAVING count(*) > 1) THEN
        PERFORM shop.reject(400);
    END IF;
    product_key := shop.catalog_link_product(t, rid);
    IF from_image THEN
        image_key := shop.catalog_link_image(t, product_key, child);
    ELSE
        variant_key := (shop.catalog_link_variant(product_key, child)).id;
    END IF;

    FOR handle IN SELECT value FROM jsonb_array_elements_text(removing) ORDER BY value COLLATE "C" LOOP
        IF from_image THEN
            variant_key := (shop.catalog_link_variant(product_key, handle)).id;
        ELSE
            image_key := shop.catalog_link_image(t, product_key, handle);
        END IF;
        UPDATE public.product_variant_product_image l SET deleted_at = now(), updated_at = now()
        WHERE l.variant_id = variant_key AND l.image_id = image_key AND l.deleted_at IS NULL;
        IF FOUND THEN changed_remove := array_append(changed_remove, handle); END IF;
    END LOOP;
    FOR handle IN SELECT value FROM jsonb_array_elements_text(adding) ORDER BY value COLLATE "C" LOOP
        IF from_image THEN
            variant_key := (shop.catalog_link_variant(product_key, handle)).id;
        ELSE
            image_key := shop.catalog_link_image(t, product_key, handle);
        END IF;
        INSERT INTO public.product_variant_product_image (id, variant_id, image_id)
        SELECT shop.uid('pvimg_'), variant_key, image_key
        WHERE NOT EXISTS (
            SELECT FROM public.product_variant_product_image l
            WHERE l.variant_id = variant_key AND l.image_id = image_key AND l.deleted_at IS NULL
        );
        IF FOUND THEN changed_add := array_append(changed_add, handle); END IF;
    END LOOP;

    SELECT count(DISTINCT CASE WHEN from_image THEN l.variant_id ELSE l.image_id END)
    INTO linked_count FROM public.product_variant_product_image l
    JOIN public.product_variant v ON v.id = l.variant_id AND v.product_id = product_key AND v.deleted_at IS NULL
    JOIN public.image i ON i.id = l.image_id AND i.product_id = product_key AND i.deleted_at IS NULL
    WHERE l.deleted_at IS NULL AND CASE WHEN from_image THEN l.image_id = image_key ELSE l.variant_id = variant_key END;
    IF linked_count > 32 THEN PERFORM shop.reject(400); END IF;
    RETURN jsonb_build_object('added', changed_add, 'removed', changed_remove);
END;
$$;

CREATE FUNCTION shop.api_post_products_id_images_variants_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_image_links(t, rid, sub_id, body, true);
$$;

CREATE FUNCTION shop.api_post_products_id_variants_images_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_image_links(t, rid, sub_id, body, false);
$$;

CREATE FUNCTION shop.catalog_link_quantity(value jsonb) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE amount numeric;
BEGIN
    IF jsonb_typeof(value) IS DISTINCT FROM 'number' OR value::text !~ '^[0-9]+(\.[0-9]{1,9})?$' THEN
        PERFORM shop.reject(400);
    END IF;
    amount := value::text::numeric;
    IF amount <= 0 OR amount > 1000000000 THEN PERFORM shop.reject(400); END IF;
    RETURN trim_scale(amount);
END;
$$;

CREATE FUNCTION shop.catalog_inventory_link_change(t text, variant_key text, item_handle text, amount numeric, lane text)
RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE item_key text;
BEGIN
    item_key := shop.catalog_inventory_id(t, item_handle);
    IF item_key IS NULL THEN
        IF lane = 'delete' THEN RETURN false; END IF;
        PERFORM shop.reject(404);
    END IF;
    PERFORM FROM public.inventory_item i WHERE i.id = item_key AND i.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND OR shop.catalog_inventory_id(t, item_handle) IS DISTINCT FROM item_key THEN
        IF lane = 'delete' THEN RETURN false; END IF;
        PERFORM shop.reject(404);
    END IF;

    IF lane = 'create' THEN
        INSERT INTO public.product_variant_inventory_item AS l (id, variant_id, inventory_item_id, required_quantity)
        VALUES (shop.uid('pvii_'), variant_key, item_key, amount)
        ON CONFLICT (variant_id, inventory_item_id) DO UPDATE SET
            required_quantity = excluded.required_quantity, deleted_at = NULL, updated_at = now()
        WHERE l.deleted_at IS NOT NULL;
        -- Repeating the same link is a no-op. Changing its quantity requires the update route.
        IF NOT FOUND AND NOT EXISTS (
            SELECT FROM public.product_variant_inventory_item l WHERE l.variant_id=variant_key
            AND l.inventory_item_id=item_key AND l.deleted_at IS NULL AND l.required_quantity=amount
        ) THEN PERFORM shop.reject(409); END IF;
    ELSIF lane = 'update' THEN
        UPDATE public.product_variant_inventory_item l SET required_quantity = amount, updated_at = now()
        WHERE l.variant_id = variant_key AND l.inventory_item_id = item_key AND l.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    ELSE
        UPDATE public.product_variant_inventory_item l SET deleted_at = now(), updated_at = now()
        WHERE l.variant_id = variant_key AND l.inventory_item_id = item_key AND l.deleted_at IS NULL;
        RETURN FOUND;
    END IF;
    RETURN true;
END;
$$;

CREATE FUNCTION shop.catalog_inventory_link_document(t text, rid text, variant public.product_variant) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    items jsonb;
    document jsonb;
BEGIN
    SELECT coalesce(jsonb_agg(jsonb_build_object('inventory_item_id', item.handle,
        'required_quantity', trim_scale(l.required_quantity), 'created_at', l.created_at,
        -- Both link writes advertise this projection, so the item the link points at travels with it,
        -- spelled the way the variant read already spells it.
        'inventory', jsonb_build_object('id', item.handle,
            'sku', coalesce(i.metadata->>'sku', item.handle), 'title', i.title,
            'unit_of_measure', i.unit_of_measure, 'requires_shipping', i.requires_shipping,
            'manage_inventory', true))
        ORDER BY item.handle COLLATE "C"), '[]'::jsonb)
    INTO items
    FROM public.product_variant_inventory_item l
    JOIN public.inventory_item i ON i.id = l.inventory_item_id AND i.deleted_at IS NULL
    CROSS JOIN LATERAL (SELECT coalesce(i.metadata->'bloodline'->>'external_id',
        substr(i.id, length('iitem_' || shop.pid(t, '')) + 1)) AS handle) item
    WHERE l.variant_id = variant.id AND l.deleted_at IS NULL AND shop.catalog_inventory_id(t, item.handle) = i.id;
    document := shop.catalog_variant_document(variant, rid);
    RETURN jsonb_build_object('variant', jsonb_build_object(
        'id', document->'id', 'product_id', rid, 'sku', document->'sku', 'title', document->'title',
        'unit_price', document->'unit_price', 'options', document->'options', 'inventory_items', items));
END;
$$;

CREATE FUNCTION shop.catalog_inventory_link_one(t text, rid text, variant_handle text, item_handle text, body jsonb, lane text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    target_variant public.product_variant;
    amount numeric;
    result jsonb;
BEGIN
    IF lane <> 'delete' AND jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF lane = 'create' THEN
        IF body - ARRAY['inventory_item_id', 'required_quantity'] <> '{}'::jsonb
            OR jsonb_typeof(body->'inventory_item_id') IS DISTINCT FROM 'string' THEN
            PERFORM shop.reject(400);
        END IF;
        item_handle := body->>'inventory_item_id';
    ELSIF lane = 'update' THEN
        IF body - 'required_quantity' <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF NOT shop.catalog_link_handle(rid) OR NOT shop.catalog_link_handle(variant_handle)
        OR NOT shop.catalog_link_handle(item_handle) THEN
        PERFORM shop.reject(400);
    END IF;
    IF lane <> 'delete' THEN amount := shop.catalog_link_quantity(body->'required_quantity'); END IF;
    target_variant := shop.catalog_link_variant(shop.catalog_link_product(t, rid), variant_handle);
    IF NOT shop.catalog_inventory_link_change(t, target_variant.id, item_handle, amount, lane) THEN
        PERFORM shop.reject(404);
    END IF;
    result := shop.catalog_inventory_link_document(t, rid, target_variant);
    IF lane = 'delete' THEN
        RETURN jsonb_build_object('id', item_handle, 'object', 'variant-inventory-item-link',
            'deleted', true, 'parent', result);
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_variantlinks_draw(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_inventory_link_one(t, rid, sub_id, third_id, body, 'create');
$$;

CREATE FUNCTION shop.api_variantlinks_settle(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_inventory_link_one(t, rid, sub_id, third_id, body, 'update');
$$;

CREATE FUNCTION shop.api_variantlinks_drop(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_inventory_link_one(t, rid, sub_id, third_id, body, 'delete');
$$;

CREATE FUNCTION shop.api_variantlinks_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    lane text;
    rows jsonb;
    entry jsonb;
    key jsonb;
    named jsonb := '[]'::jsonb;
    product_key text;
    variant_key text;
    amount numeric;
    written jsonb;
    result jsonb := '{}'::jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF NOT shop.catalog_link_handle(rid) OR body - ARRAY['create', 'update', 'delete'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    FOREACH lane IN ARRAY ARRAY['create', 'update', 'delete'] LOOP
        rows := coalesce(body->lane, '[]'::jsonb);
        IF jsonb_typeof(rows) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(rows) > 8 THEN PERFORM shop.reject(400); END IF;
        FOR entry IN SELECT value FROM jsonb_array_elements(rows) LOOP
            IF jsonb_typeof(entry) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
            IF jsonb_typeof(entry->'variant_id') IS DISTINCT FROM 'string'
                OR jsonb_typeof(entry->'inventory_item_id') IS DISTINCT FROM 'string'
                OR NOT shop.catalog_link_handle(entry->>'variant_id')
                OR NOT shop.catalog_link_handle(entry->>'inventory_item_id')
                OR (lane = 'delete' AND entry - ARRAY['variant_id', 'inventory_item_id'] <> '{}'::jsonb)
                OR (lane <> 'delete' AND entry - ARRAY['variant_id', 'inventory_item_id', 'required_quantity'] <> '{}'::jsonb)
            THEN PERFORM shop.reject(400); END IF;
            IF lane <> 'delete' THEN PERFORM shop.catalog_link_quantity(entry->'required_quantity'); END IF;
            key := jsonb_build_object('variant', entry->>'variant_id', 'item', entry->>'inventory_item_id');
            IF named @> jsonb_build_array(key) THEN PERFORM shop.reject(400); END IF;
            named := named || jsonb_build_array(key);
        END LOOP;
    END LOOP;
    IF named = '[]'::jsonb THEN PERFORM shop.reject(400); END IF;

    product_key := shop.catalog_link_product(t, rid);
    -- Lock item rows in one order across products, before changing any link.
    PERFORM FROM public.inventory_item i
    WHERE i.id IN (SELECT shop.catalog_inventory_id(t, value->>'item') FROM jsonb_array_elements(named))
      AND i.deleted_at IS NULL
    ORDER BY i.id COLLATE "C" FOR UPDATE;

    FOREACH lane IN ARRAY ARRAY['create', 'update', 'delete'] LOOP
        rows := coalesce(body->lane, '[]'::jsonb);
        written := '[]'::jsonb;
        FOR entry IN SELECT value FROM jsonb_array_elements(rows)
            ORDER BY (value->>'variant_id') COLLATE "C", (value->>'inventory_item_id') COLLATE "C"
        LOOP
            variant_key := (shop.catalog_link_variant(product_key, entry->>'variant_id')).id;
            amount := CASE WHEN lane = 'delete' THEN NULL ELSE shop.catalog_link_quantity(entry->'required_quantity') END;
            IF shop.catalog_inventory_link_change(t, variant_key, entry->>'inventory_item_id', amount, lane) THEN
                written := written || jsonb_build_array(
                    CASE WHEN lane = 'delete' THEN entry ELSE entry || jsonb_build_object('required_quantity', amount) END);
            END IF;
        END LOOP;
        result := result || jsonb_build_object(lane || 'd', written);
    END LOOP;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_variant_images(t text, who text, rid text, handle text, third_id text, filters jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    product_key text;
    variant_key text;
    page_limit integer;
    page_offset integer;
    allowed CONSTANT text[] := ARRAY['id','url','rank','metadata','created_at','updated_at'];
    fields text[] := allowed;
    result jsonb;
BEGIN
    PERFORM shop.catalog_variant_check_query(filters - 'order');
    IF filters ? 'q' OR coalesce(filters->>'order', 'rank') NOT IN ('rank','-rank') THEN
        PERFORM shop.reject(400);
    END IF;
    IF filters ? 'fields' THEN
        fields := string_to_array(filters->>'fields', ',');
        IF cardinality(fields) = 0 OR NOT fields <@ allowed THEN PERFORM shop.reject(400); END IF;
    END IF;
    page_limit := coalesce((filters->>'limit')::integer, 50);
    page_offset := coalesce((filters->>'offset')::integer, 0);
    product_key := (shop.catalog_variant_parent(t, rid, false)).id;
    SELECT v.id INTO variant_key FROM public.product_variant v
    WHERE v.product_id = product_key AND v.deleted_at IS NULL AND v.metadata->>'external_id' = handle;
    WITH linked AS (
        SELECT i.*, CASE WHEN filters->>'order' = '-rank' THEN -i.rank ELSE i.rank END AS sort_rank
        FROM public.image i
        JOIN public.product_variant_product_image l ON l.image_id = i.id
        WHERE l.variant_id = variant_key AND i.product_id = product_key
          AND l.deleted_at IS NULL AND i.deleted_at IS NULL
    ), page AS (
        SELECT * FROM linked ORDER BY sort_rank, id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM linked),
        'limit', page_limit, 'offset', page_offset, 'images', coalesce(jsonb_agg(
            (SELECT jsonb_object_agg(f.key, f.value) FROM jsonb_each(to_jsonb(p) ||
                jsonb_build_object('id', substr(p.id, length(shop.pid(t, '')) + 1))) f
             WHERE f.key = ANY(fields)) ORDER BY p.sort_rank, p.id), '[]'::jsonb))
    INTO result FROM page p;
    RETURN result;
END;
$$;
