GRANT UPDATE (reserved_quantity, raw_reserved_quantity, incoming_quantity,
    raw_incoming_quantity, deleted_at) ON public.inventory_level TO shop;
GRANT SELECT (inventory_item_id, location_id, quantity, deleted_at)
    ON public.reservation_item TO shop;
GRANT UPDATE (updated_at) ON public.inventory_item TO shop;
GRANT SELECT ON public.stock_location TO shop;
GRANT UPDATE (updated_at) ON public.stock_location TO shop;

CREATE FUNCTION shop.catalog_level_handle(value jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(value) IS DISTINCT FROM 'string'
       OR (value #>> '{}') COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR (value #>> '{}') COLLATE "C" !~ '[a-z0-9]' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN value #>> '{}';
END $$;

CREATE FUNCTION shop.catalog_level_quantity(value jsonb, whole boolean DEFAULT false) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE amount numeric;
BEGIN
    IF jsonb_typeof(value) IS DISTINCT FROM 'number' THEN PERFORM shop.reject(400); END IF;
    amount := (value #>> '{}')::numeric;
    IF amount NOT BETWEEN 0 AND 1000000000 OR scale(amount) > (CASE WHEN whole THEN 0 ELSE 9 END) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN trim_scale(amount);
END $$;

CREATE FUNCTION shop.catalog_level_doc(level public.inventory_level, item text, place text)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', coalesce(level.metadata->>'catalog_level_id', level.id),
        'inventory_item_id', item, 'product', item, 'location', place, 'location_id', place,
        'available', trim_scale(level.stocked_quantity - level.reserved_quantity),
        'available_quantity', trim_scale(level.stocked_quantity - level.reserved_quantity),
        'reserved', trim_scale(level.reserved_quantity), 'reserved_quantity', trim_scale(level.reserved_quantity),
        'in_stock', trim_scale(level.stocked_quantity), 'stocked_quantity', trim_scale(level.stocked_quantity),
        'incoming', trim_scale(level.incoming_quantity), 'incoming_quantity', trim_scale(level.incoming_quantity),
        'object', 'inventory-level', 'metadata', NULL, 'created_at', level.created_at)
$$;

CREATE FUNCTION shop.catalog_level_rows(t text)
RETURNS TABLE (level public.inventory_level, item text, place text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT l, i.external_id,
           CASE WHEN s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL THEN 'main'
                ELSE s.metadata->>'external_id' END
    FROM shop.catalog_inventory_items(t, NULL) i
    JOIN public.inventory_level l ON l.inventory_item_id = i.physical_id AND l.deleted_at IS NULL
    JOIN public.stock_location s ON s.id = l.location_id AND s.deleted_at IS NULL
    WHERE s.metadata->>'tenant' = t OR (s.metadata->>'tenant' IS NULL AND s.id = 'loc_' || t)
$$;

CREATE FUNCTION shop.catalog_level_parent(t text, item text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_inventory_document(t, item, shop.catalog_inventory_id(t, item))
$$;

CREATE FUNCTION shop.catalog_level_lock_item(t text, item text) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE inventory_id text := shop.catalog_inventory_id(t, item);
BEGIN
    PERFORM FROM public.inventory_item i WHERE i.id = inventory_id AND i.deleted_at IS NULL
    FOR NO KEY UPDATE;
    IF NOT FOUND OR shop.catalog_inventory_id(t, item) IS DISTINCT FROM inventory_id THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN inventory_id;
END $$;

CREATE FUNCTION shop.catalog_level_insert(t text, item text, body jsonb, whole boolean DEFAULT false)
RETURNS public.inventory_level LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    inventory_id text;
    place text;
    location_id text;
    handle text;
    stocked numeric;
    reserved numeric := 0;
    incoming numeric := 0;
    result public.inventory_level;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'location_id' AND NOT whole THEN
        IF body - ARRAY['location_id','stocked_quantity','incoming_quantity'] <> '{}' THEN
            PERFORM shop.reject(400);
        END IF;
        place := shop.catalog_level_handle(body->'location_id');
        handle := shop.uid('level_');
        stocked := shop.catalog_level_quantity(coalesce(body->'stocked_quantity','0'::jsonb));
        incoming := shop.catalog_level_quantity(coalesce(body->'incoming_quantity','0'::jsonb));
    ELSE
        IF body - ARRAY['id','location','available','reserved'] <> '{}' THEN PERFORM shop.reject(400); END IF;
        handle := shop.catalog_level_handle(body->'id');
        place := shop.catalog_level_handle(body->'location');
        reserved := shop.catalog_level_quantity(body->'reserved', whole);
        stocked := shop.catalog_level_quantity(body->'available', whole) + reserved;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('shop.catalog.level:' || t, 0));
    inventory_id := shop.catalog_level_lock_item(t, item);
    location_id := shop.catalog_inventory_location(t, place);
    IF location_id IS NULL THEN RAISE SQLSTATE 'BC429' USING MESSAGE = place; END IF;
    PERFORM FROM public.stock_location s
    WHERE s.id = location_id AND s.deleted_at IS NULL FOR SHARE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF EXISTS (SELECT FROM shop.catalog_level_rows(t) r
               WHERE coalesce((r.level).metadata->>'catalog_level_id', (r.level).id) = handle) THEN
        PERFORM shop.reject(409);
    END IF;

    INSERT INTO public.inventory_level (id, inventory_item_id, location_id, stocked_quantity,
        reserved_quantity, incoming_quantity, raw_stocked_quantity, raw_reserved_quantity,
        raw_incoming_quantity, metadata)
    VALUES (shop.uid('ilevel_'), inventory_id, location_id, stocked, reserved, incoming,
        shop.raw(stocked), shop.raw(reserved), shop.raw(incoming),
        jsonb_build_object('catalog_level_id', handle))
    ON CONFLICT DO NOTHING RETURNING * INTO result;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN result;
END $$;

CREATE FUNCTION shop.catalog_level_adjust(t text, item text, place text, body jsonb, batch boolean DEFAULT false)
RETURNS public.inventory_level LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    inventory_id text;
    stock_location_id text;
    modern boolean;
    result public.inventory_level;
    stocked numeric;
    reserved numeric;
    incoming numeric;
    held numeric;
    violations text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;
    modern := NOT (body ? 'available' OR body ? 'reserved');
    IF modern THEN
        IF body - ARRAY['stocked_quantity','incoming_quantity','id'] <> '{}'
           OR NOT (body ? 'stocked_quantity' OR body ? 'incoming_quantity')
           OR (body ? 'id' AND NOT batch) THEN PERFORM shop.reject(400); END IF;
        IF NOT batch THEN
            SELECT string_agg(format('Value for field %L too small, expected at least: ''0''', key), '; ' ORDER BY pos)
            INTO violations FROM unnest(ARRAY['stocked_quantity','incoming_quantity']) WITH ORDINALITY AS fields(key,pos)
            WHERE jsonb_typeof(body->key) = 'number' AND body->key < '0'::jsonb;
            IF violations IS NOT NULL THEN
                RAISE SQLSTATE 'BC430' USING MESSAGE = 'Invalid request: ' || violations;
            END IF;
        END IF;
        IF body ? 'stocked_quantity' THEN stocked := shop.catalog_level_quantity(body->'stocked_quantity'); END IF;
        IF body ? 'incoming_quantity' THEN incoming := shop.catalog_level_quantity(body->'incoming_quantity'); END IF;
    ELSE
        IF body - ARRAY['available','reserved'] <> '{}' THEN PERFORM shop.reject(400); END IF;
        reserved := shop.catalog_level_quantity(body->'reserved');
        stocked := shop.catalog_level_quantity(body->'available') + reserved;
    END IF;
    inventory_id := shop.catalog_level_lock_item(t, item);
    stock_location_id := shop.catalog_inventory_location(t, place);
    SELECT l.* INTO result FROM public.inventory_level l WHERE l.inventory_item_id = inventory_id
        AND l.location_id = stock_location_id AND l.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF body ? 'id' AND shop.catalog_level_handle(body->'id') <>
        coalesce(result.metadata->>'catalog_level_id', result.id) THEN PERFORM shop.reject(404); END IF;

    SELECT coalesce(sum(r.quantity), 0) INTO held
    FROM public.reservation_item r WHERE r.inventory_item_id = inventory_id
        AND r.location_id = stock_location_id AND r.deleted_at IS NULL;
    stocked := coalesce(stocked, result.stocked_quantity);
    reserved := coalesce(reserved, result.reserved_quantity);
    incoming := coalesce(incoming, result.incoming_quantity);
    IF reserved < held OR stocked < reserved
       OR (NOT modern AND NOT batch AND (result.reserved_quantity > 0 OR result.incoming_quantity > 0)) THEN
        PERFORM shop.reject(409);
    END IF;
    UPDATE public.inventory_level l SET stocked_quantity = stocked, reserved_quantity = reserved,
        incoming_quantity = incoming, raw_stocked_quantity = shop.raw(stocked),
        raw_reserved_quantity = shop.raw(reserved), raw_incoming_quantity = shop.raw(incoming), updated_at = now()
    WHERE l.id = result.id RETURNING * INTO result;
    RETURN result;
END $$;

CREATE FUNCTION shop.catalog_level_remove(t text, item text, place text, by_id text,
    batch boolean, forced boolean)
RETURNS public.inventory_level LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    inventory_id text := shop.catalog_level_lock_item(t, item);
    stock_location_id text;
    result public.inventory_level;
BEGIN
    stock_location_id := shop.catalog_inventory_location(t, place);
    SELECT l.* INTO result FROM public.inventory_level l
    WHERE l.inventory_item_id = inventory_id AND l.location_id = stock_location_id
        AND l.deleted_at IS NULL AND (by_id IS NULL OR by_id = coalesce(l.metadata->>'catalog_level_id', l.id))
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF NOT batch AND EXISTS (
        SELECT FROM public.reservation_item r WHERE r.inventory_item_id = inventory_id
            AND r.location_id = stock_location_id AND r.deleted_at IS NULL
            AND r.metadata->>'kind' = 'shelf') THEN
        RAISE SQLSTATE 'BC428' USING MESSAGE = 'reserved';
    END IF;
    -- The published default shelf is required by native product reads and checkout.
    IF result.id = 'ilevel_' || substr(inventory_id, 7) OR result.reserved_quantity > 0
       OR result.incoming_quantity > 0
       OR shop.active_order_stock(t, inventory_id, result.id)
       OR EXISTS (SELECT FROM public.reservation_item r WHERE r.inventory_item_id = inventory_id
          AND r.location_id = stock_location_id AND r.deleted_at IS NULL) THEN
        PERFORM shop.reject(409);
    END IF;
    IF batch AND NOT forced AND result.stocked_quantity > 0 THEN
        RAISE SQLSTATE 'BC425' USING MESSAGE = place;
    END IF;
    UPDATE public.inventory_level SET deleted_at = now(), updated_at = now() WHERE id = result.id;
    RETURN result;
END $$;

CREATE FUNCTION shop.catalog_level_external_location(level public.inventory_level) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(s.metadata->>'external_id', 'main') FROM public.stock_location s WHERE s.id = level.location_id
$$;

CREATE FUNCTION shop.catalog_stock_level_doc(level public.inventory_level, item text, place text)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', coalesce(level.metadata->>'catalog_level_id', level.id),
        'product', item, 'location', place, 'available', trim_scale(level.stocked_quantity - level.reserved_quantity),
        'reserved', trim_scale(level.reserved_quantity), 'in_stock', trim_scale(level.stocked_quantity),
        'created_at', level.created_at)
$$;

CREATE FUNCTION shop.api_get_stock_levels(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('stock_levels', coalesce(jsonb_agg(
        (shop.catalog_stock_level_doc(r.level, r.item, r.place) - 'in_stock')
        ORDER BY coalesce((r.level).metadata->>'catalog_level_id', (r.level).id)), '[]'))
    FROM shop.catalog_level_rows(t) r
$$;

CREATE FUNCTION shop.api_get_stock_levels_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE response jsonb;
BEGIN
    SELECT shop.catalog_stock_level_doc(r.level, r.item, r.place) INTO response
    FROM shop.catalog_level_rows(t) r
    WHERE coalesce((r.level).metadata->>'catalog_level_id', (r.level).id) = rid;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('stock_level', response);
END $$;

CREATE FUNCTION shop.api_post_stock_levels(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item text := shop.catalog_level_handle(body->'product');
    level public.inventory_level;
BEGIN
    level := shop.catalog_level_insert(t, item, body - 'product', true);
    RETURN jsonb_build_object('stock_level', shop.catalog_stock_level_doc(level, item,
        shop.catalog_level_external_location(level)));
END $$;

CREATE FUNCTION shop.api_get_inventory_items_id_location_levels(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 50;
    page_offset integer := 0;
    locations text[] := ARRAY[]::text[];
    filter_value jsonb;
    filter_entry jsonb;
    rows jsonb;
    total bigint;
    inventory_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['limit','offset','location_id'] <> '{}' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'limit' THEN
        IF jsonb_typeof(body->'limit') <> 'string' OR body->>'limit' !~ '^[0-9]{1,7}$' THEN
            PERFORM shop.reject(400);
        END IF;
        page_limit := (body->>'limit')::integer;
    END IF;
    IF body ? 'offset' THEN
        IF jsonb_typeof(body->'offset') <> 'string' OR body->>'offset' !~ '^[0-9]{1,7}$' THEN
            PERFORM shop.reject(400);
        END IF;
        page_offset := (body->>'offset')::integer;
    END IF;
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;
    IF body ? 'location_id' THEN
        filter_value := body->'location_id';
        IF jsonb_typeof(filter_value) = 'string' THEN filter_value := jsonb_build_array(filter_value); END IF;
        IF jsonb_typeof(filter_value) <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(filter_value) NOT BETWEEN 1 AND 64 THEN PERFORM shop.reject(400); END IF;
        FOR filter_entry IN SELECT value FROM jsonb_array_elements(filter_value) LOOP
            IF jsonb_typeof(filter_entry) <> 'string'
               OR octet_length(filter_entry #>> '{}') NOT BETWEEN 1 AND 128 THEN PERFORM shop.reject(400); END IF;
            locations := array_append(locations, shop.catalog_inventory_location(t, filter_entry #>> '{}'));
        END LOOP;
    END IF;
    inventory_id := shop.catalog_inventory_id(t, rid);
    IF inventory_id IS NULL THEN PERFORM shop.reject(404); END IF;
    WITH matching AS (
        SELECT r.level, r.place FROM shop.catalog_level_rows(t) r
        WHERE (r.level).inventory_item_id = inventory_id
          AND (cardinality(locations) = 0 OR (r.level).location_id = ANY(locations))
    ), page AS (
        SELECT * FROM matching ORDER BY place LIMIT page_limit OFFSET page_offset
    )
    SELECT coalesce(jsonb_agg(shop.catalog_level_doc(page.level, rid, page.place) ORDER BY page.place), '[]'),
           (SELECT count(*) FROM matching)
    INTO rows, total FROM page;
    RETURN jsonb_build_object('inventory_item_id', rid, 'location_levels', rows,
        'inventory_levels', rows, 'count', total, 'limit', page_limit, 'offset', page_offset);
END $$;

CREATE FUNCTION shop.api_post_inventory_items_id_location_levels(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE level public.inventory_level := shop.catalog_level_insert(t, rid, body);
BEGIN
    RETURN jsonb_build_object('location_level', shop.catalog_level_doc(level, rid,
        shop.catalog_level_external_location(level)), 'inventory_item', shop.catalog_level_parent(t, rid));
END $$;

CREATE FUNCTION shop.api_post_inventory_items_id_location_levels_location(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE level public.inventory_level := shop.catalog_level_adjust(t, rid, sub_id, body);
BEGIN
    RETURN jsonb_build_object('location_level', shop.catalog_level_doc(level, rid,
        shop.catalog_level_external_location(level)), 'inventory_item', shop.catalog_level_parent(t, rid));
END $$;

CREATE FUNCTION shop.api_delete_inventory_items_id_location_levels_location(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    level public.inventory_level := shop.catalog_level_remove(t, rid, sub_id, NULL, false, false);
    response jsonb := shop.catalog_level_doc(level, rid, shop.catalog_level_external_location(level));
BEGIN
    RETURN jsonb_build_object('id', response->'id', 'deleted', true, 'object', 'inventory-level',
        'parent', shop.catalog_level_parent(t, rid));
END $$;

CREATE FUNCTION shop.catalog_level_batch(t text, item text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    lane text;
    entry jsonb;
    creates jsonb := '[]';
    updates jsonb := '[]';
    deletes jsonb := '[]';
    created jsonb := '[]';
    updated jsonb := '[]';
    deleted jsonb := '[]';
    level public.inventory_level;
    product_key text;
    location_key text;
    inventory_id text;
    item_name text;
    place text;
    handle text;
    pair text;
    pairs text[] := ARRAY[]::text[];
    forced boolean := false;
    legacy boolean;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['create','update','delete','force'] <> '{}'
       OR (body ? 'force' AND jsonb_typeof(body->'force') <> 'boolean') THEN PERFORM shop.reject(400); END IF;
    forced := coalesce((body->>'force')::boolean, false);
    FOR lane, entry IN SELECT key, value FROM jsonb_each(body - 'force') LOOP
        IF jsonb_typeof(entry) <> 'array' THEN PERFORM shop.reject(400); END IF;
    END LOOP;
    creates := coalesce(body->'create', '[]');
    updates := coalesce(body->'update', '[]');
    deletes := coalesce(body->'delete', '[]');
    IF jsonb_array_length(creates) + jsonb_array_length(updates) + jsonb_array_length(deletes) > 8 THEN
        PERFORM shop.reject(400);
    END IF;
    legacy := body ? 'update' AND body ? 'delete' AND (NOT body ? 'force' OR jsonb_array_length(deletes) > 0);

    FOR lane, entry IN
        SELECT 'create', value FROM jsonb_array_elements(creates)
        UNION ALL SELECT 'update', value FROM jsonb_array_elements(updates)
    LOOP
        IF jsonb_typeof(entry) <> 'object' THEN PERFORM shop.reject(400); END IF;
        IF lane = 'create' AND entry ? 'id' AND NOT legacy THEN PERFORM shop.reject(400); END IF;
        product_key := CASE WHEN entry ? 'location_id' THEN 'inventory_item_id' ELSE 'product' END;
        location_key := CASE WHEN entry ? 'location_id' THEN 'location_id' ELSE 'location' END;
        item_name := CASE WHEN item = '' THEN shop.catalog_level_handle(entry->product_key) ELSE item END;
        IF item <> '' AND (entry ? 'product' OR entry ? 'inventory_item_id') THEN PERFORM shop.reject(400); END IF;
        place := shop.catalog_level_handle(entry->location_key);
        pair := item_name || '.' || coalesce(shop.catalog_inventory_location(t, place), place);
        IF pair = ANY(pairs) THEN PERFORM shop.reject(400); END IF;
        pairs := array_append(pairs, pair);
    END LOOP;
    IF (SELECT count(DISTINCT shop.catalog_level_handle(value)) FROM jsonb_array_elements(deletes))
       <> jsonb_array_length(deletes) THEN PERFORM shop.reject(400); END IF;

    -- A single tenant-scoped lock serializes creation of external level handles.
    PERFORM pg_advisory_xact_lock(hashtextextended('shop.catalog.level:' || t, 0));
    -- Reservation and individual level writes take the same item lock before touching a shelf.
    FOR inventory_id IN
        SELECT DISTINCT ids.id FROM (
            SELECT shop.catalog_inventory_id(t, item) AS id WHERE item <> ''
            UNION ALL SELECT shop.catalog_inventory_id(t, split_part(target, '.', 1)) FROM unnest(pairs) target
            UNION ALL
            SELECT (r.level).inventory_item_id FROM shop.catalog_level_rows(t) r
            WHERE coalesce((r.level).metadata->>'catalog_level_id', (r.level).id)
                IN (SELECT jsonb_array_elements_text(deletes))
              AND ($2 = '' OR r.item = $2)
        ) ids ORDER BY ids.id
    LOOP
        PERFORM FROM public.inventory_item i WHERE i.id = inventory_id AND i.deleted_at IS NULL FOR NO KEY UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END LOOP;

    FOR handle IN SELECT value FROM jsonb_array_elements_text(deletes) ORDER BY value LOOP
        SELECT r.item, r.place INTO item_name, place FROM shop.catalog_level_rows(t) r
        WHERE coalesce((r.level).metadata->>'catalog_level_id', (r.level).id) = handle
          AND ($2 = '' OR r.item = $2);
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        level := shop.catalog_level_remove(t, item_name, place, handle, true, forced);
        deleted := deleted || to_jsonb(handle);
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(updates) LOOP
        product_key := CASE WHEN entry ? 'location_id' THEN 'inventory_item_id' ELSE 'product' END;
        location_key := CASE WHEN entry ? 'location_id' THEN 'location_id' ELSE 'location' END;
        item_name := CASE WHEN item = '' THEN entry->>product_key ELSE item END;
        place := entry->>location_key;
        level := shop.catalog_level_adjust(t, item_name, place, entry - ARRAY[product_key, location_key], true);
        updated := updated || shop.catalog_level_doc(level, item_name, shop.catalog_level_external_location(level));
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(creates) LOOP
        product_key := CASE WHEN entry ? 'location_id' THEN 'inventory_item_id' ELSE 'product' END;
        item_name := CASE WHEN item = '' THEN entry->>product_key ELSE item END;
        level := shop.catalog_level_insert(t, item_name, entry - product_key);
        created := created || shop.catalog_level_doc(level, item_name, shop.catalog_level_external_location(level));
    END LOOP;
    RETURN jsonb_build_object('created',
        (SELECT coalesce(jsonb_agg(value ORDER BY value->>'id'), '[]') FROM jsonb_array_elements(created)),
        'updated', (SELECT coalesce(jsonb_agg(value ORDER BY value->>'id'), '[]') FROM jsonb_array_elements(updated)),
        'deleted', deleted);
END $$;

CREATE FUNCTION shop.api_levelbatch_post_inventory_items_id_location_levels_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_level_batch(t, rid, body)
$$;

CREATE FUNCTION shop.api_levelbatch_post_inventory_items_location_levels_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_level_batch(t, '', body)
$$;
