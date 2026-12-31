CREATE FUNCTION shop.catalog_inventory_items(t text, rid text)
RETURNS TABLE (physical_id text, external_id text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT i.id, coalesce(i.metadata->'bloodline'->>'external_id', p.metadata->>'external_id')
    FROM public.inventory_item i
    LEFT JOIN public.product p ON p.id = substr(i.id, 7)
        AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    WHERE i.deleted_at IS NULL
      AND (rid IS NULL OR i.id = 'iitem_' || shop.pid(t, rid))
      AND (
        (i.metadata->'bloodline'->>'tenant' = t
         AND i.id = 'iitem_' || shop.pid(t, i.metadata->'bloodline'->>'external_id')
         AND (rid IS NULL OR i.metadata->'bloodline'->>'external_id' = rid))
        OR (i.metadata->'bloodline' IS NULL AND p.id IS NOT NULL
            AND i.id = 'iitem_' || shop.pid(t, p.metadata->>'external_id')
            AND (rid IS NULL OR p.metadata->>'external_id' = rid))
      )
$$;

CREATE FUNCTION shop.catalog_inventory_id(t text, rid text) RETURNS text
LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT physical_id FROM shop.catalog_inventory_items(t, rid)
$$;

CREATE FUNCTION shop.catalog_inventory_location(t text, rid text) RETURNS text
LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT l.id FROM public.stock_location l
    WHERE l.deleted_at IS NULL
      AND ((l.id = shop.pid(t, rid) AND l.metadata @> jsonb_build_object('tenant', t, 'external_id', rid))
        OR (l.id = 'loc_' || t AND l.metadata->>'tenant' IS NULL AND rid IN ('main', l.id)))
    ORDER BY (l.id = 'loc_' || t AND rid = 'main') DESC
    LIMIT 1
$$;

CREATE FUNCTION shop.catalog_inventory_document(t text, rid text, item_id text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT to_jsonb(i) - ARRAY['deleted_at','thumbnail'] || jsonb_build_object(
        'id', rid, 'sku', coalesce(i.metadata->>'sku', rid), 'object', 'inventory-item',
        'metadata', i.metadata->'document',
        'stocked_quantity', levels.stocked, 'reserved_quantity', levels.reserved,
        'location_levels', levels.documents) || coalesce(i.metadata->'measurements', '{}'::jsonb)
    FROM public.inventory_item i
    CROSS JOIN LATERAL (
        SELECT trim_scale(coalesce(sum(l.stocked_quantity), 0)) AS stocked,
               trim_scale(coalesce(sum(l.reserved_quantity), 0)) AS reserved,
               coalesce(jsonb_agg(jsonb_build_object(
                   'id', coalesce(l.metadata->>'catalog_level_id', l.id), 'inventory_item_id', rid, 'location_id', loc.external_id, 'location', loc.external_id,
                   'available', trim_scale(l.stocked_quantity - l.reserved_quantity),
                   'available_quantity', trim_scale(l.stocked_quantity - l.reserved_quantity),
                   'reserved', trim_scale(l.reserved_quantity), 'reserved_quantity', trim_scale(l.reserved_quantity),
                   'in_stock', trim_scale(l.stocked_quantity), 'stocked_quantity', trim_scale(l.stocked_quantity),
                   'incoming', trim_scale(l.incoming_quantity), 'incoming_quantity', trim_scale(l.incoming_quantity),
                   'object', 'inventory-level', 'metadata', NULL, 'created_at', l.created_at)
                   ORDER BY loc.external_id), '[]'::jsonb) AS documents
        FROM public.inventory_level l
        JOIN public.stock_location s ON s.id = l.location_id AND s.deleted_at IS NULL
        CROSS JOIN LATERAL (SELECT CASE WHEN s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL THEN 'main'
            ELSE s.metadata->>'external_id' END AS external_id) loc
        WHERE l.inventory_item_id = i.id AND l.deleted_at IS NULL
          AND ((s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL) OR s.metadata->>'tenant' = t)
    ) levels
    WHERE i.id = item_id
$$;

CREATE FUNCTION shop.api_get_inventory_items_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item_id text := shop.catalog_inventory_id(t, rid);
BEGIN
    IF item_id IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('inventory_item', shop.catalog_inventory_document(t, rid, item_id));
END
$$;

CREATE FUNCTION shop.api_get_inventory_items(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    term text := body->>'q';
    sought_sku text := body->>'sku';
    shelves jsonb := body->'location_levels[location_id]';
    sought jsonb := body->'id';
    locations text[];
    identifiers text[];
    result jsonb;
BEGIN
    IF body - ARRAY['q','sku','fields','limit','offset','id','location_levels[location_id]'] <> '{}'
       OR body ? 'limit' AND coalesce(body->>'limit', '') !~ '^[0-9]{1,7}$'
       OR body ? 'offset' AND coalesce(body->>'offset', '') !~ '^[0-9]{1,7}$'
       OR body ? 'fields' AND coalesce(body->>'fields','') NOT IN (
           '*location_levels','location_levels','*location_levels,location_levels','location_levels,*location_levels')
       OR body ? 'q' AND (jsonb_typeof(body->'q') <> 'string' OR coalesce(octet_length(term),0) NOT BETWEEN 1 AND 128 OR term ~ '[[:cntrl:]]')
       OR body ? 'sku' AND NOT shop.catalog_inventory_sku(sought_sku) THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;
    IF shelves IS NOT NULL THEN
        IF jsonb_typeof(shelves) <> 'array' THEN shelves := jsonb_build_array(shelves); END IF;
        IF jsonb_array_length(shelves) NOT BETWEEN 1 AND 16 OR EXISTS (
            SELECT FROM jsonb_array_elements(shelves) AS e(value)
            WHERE jsonb_typeof(e.value) <> 'string' OR NOT shop.catalog_inventory_sku(e.value #>> '{}')
        ) THEN PERFORM shop.reject(400); END IF;
        locations := ARRAY(SELECT shop.catalog_inventory_location(t, e.value)
            FROM jsonb_array_elements_text(shelves) AS e(value));
    END IF;
    IF sought IS NOT NULL THEN
        IF jsonb_typeof(sought) = 'string' THEN sought := jsonb_build_array(sought); END IF;
        IF jsonb_typeof(sought) <> 'array' OR jsonb_array_length(sought) NOT BETWEEN 1 AND 16 OR EXISTS (
            SELECT FROM jsonb_array_elements(sought) AS e(value)
            WHERE jsonb_typeof(e.value) <> 'string' OR NOT shop.catalog_inventory_sku(e.value #>> '{}')
        ) THEN PERFORM shop.reject(400); END IF;
        identifiers := ARRAY(SELECT shop.catalog_inventory_id(t, e.value)
            FROM jsonb_array_elements_text(sought) AS e(value));
    END IF;

    WITH matched AS (
        SELECT owned.* FROM shop.catalog_inventory_items(t, NULL) owned
        JOIN public.inventory_item i ON i.id = owned.physical_id
        WHERE (sought_sku IS NULL OR coalesce(i.metadata->>'sku', owned.external_id) = sought_sku)
          AND (identifiers IS NULL OR owned.physical_id = ANY(identifiers))
          AND (term IS NULL OR strpos(lower(owned.external_id), lower(term)) > 0 OR strpos(lower(i.metadata->>'sku'), lower(term)) > 0
             OR strpos(lower(i.title), lower(term)) > 0 OR strpos(lower(i.description), lower(term)) > 0)
          AND (locations IS NULL OR EXISTS (SELECT FROM public.inventory_level l
              WHERE l.inventory_item_id = i.id AND l.deleted_at IS NULL AND l.location_id = ANY(locations)))
    ), page AS (
        SELECT * FROM matched ORDER BY external_id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('inventory_items', coalesce(jsonb_agg(
        shop.catalog_inventory_document(t, page.external_id, page.physical_id)
        ORDER BY page.external_id), '[]'::jsonb), 'count', (SELECT count(*) FROM matched),
        'limit', page_limit, 'offset', page_offset)
    INTO result FROM page;
    RETURN result;
END
$$;

CREATE FUNCTION shop.catalog_inventory_sku(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(octet_length(value) BETWEEN 1 AND 64
        AND value COLLATE "C" ~ '^[A-Za-z0-9._@~-]+( [A-Za-z0-9._@~-]+)*$', false)
$$;

CREATE FUNCTION shop.catalog_inventory_count(value jsonb, fractional boolean, minimum numeric) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    amount numeric;
    digits text := value #>> '{}';
BEGIN
    IF (value IS NULL) OR (jsonb_typeof(value) <> 'number' AND
          (NOT fractional OR jsonb_typeof(value) <> 'string'))
       OR digits IS NULL
       OR digits !~ (CASE WHEN fractional THEN '^[0-9]{1,10}(\.[0-9]{1,9})?$' ELSE '^[0-9]{1,10}$' END) THEN
        PERFORM shop.reject(400);
    END IF;
    amount := digits::numeric;
    IF amount NOT BETWEEN minimum AND 1000000000 THEN PERFORM shop.reject(400); END IF;
    RETURN trim_scale(amount);
END
$$;

CREATE FUNCTION shop.catalog_inventory_validate(body jsonb, creating boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    member record;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    FOR member IN SELECT key, value FROM jsonb_each(body) LOOP
        CASE member.key
            WHEN 'title', 'description', 'origin_country', 'hs_code', 'mid_code', 'material', 'unit_of_measure' THEN
                IF jsonb_typeof(member.value) NOT IN ('string','null')
                   OR jsonb_typeof(member.value) = 'string' AND octet_length(member.value #>> '{}')
                       NOT BETWEEN 1 AND (CASE member.key WHEN 'description' THEN 4096
                           WHEN 'title' THEN 512 WHEN 'material' THEN 512 ELSE 64 END) THEN
                    PERFORM shop.reject(400);
                END IF;
            WHEN 'weight', 'length', 'height', 'width' THEN
                IF jsonb_typeof(member.value) <> 'number' THEN PERFORM shop.reject(400); END IF;
                PERFORM shop.catalog_inventory_count(member.value, true, 0);
            WHEN 'requires_shipping' THEN
                IF jsonb_typeof(member.value) <> 'boolean' THEN PERFORM shop.reject(400); END IF;
            WHEN 'metadata' THEN
                IF jsonb_typeof(member.value) NOT IN ('object','null') THEN PERFORM shop.reject(400); END IF;
            WHEN 'sku' THEN
                IF NOT creating OR (jsonb_typeof(member.value) IS DISTINCT FROM 'null' AND
                    (jsonb_typeof(member.value) <> 'string' OR NOT shop.catalog_inventory_sku(member.value #>> '{}')))
                THEN PERFORM shop.reject(400); END IF;
            WHEN 'location_levels' THEN
                IF NOT creating OR jsonb_typeof(member.value) <> 'array' THEN PERFORM shop.reject(400); END IF;
                IF jsonb_array_length(member.value) NOT BETWEEN 1 AND 32 THEN PERFORM shop.reject(400); END IF;
            ELSE PERFORM shop.reject(400);
        END CASE;
    END LOOP;
END
$$;

-- Medusa uses integer columns for dimensions. Keep the submitted decimal in the
-- native metadata when it needs more precision than the column can represent.
CREATE FUNCTION shop.catalog_inventory_measurements(body jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(field, to_jsonb(trim_scale(value::numeric))), '{}'::jsonb)
    FROM jsonb_each(body) AS entry(field, value) WHERE field IN ('weight','length','height','width')
$$;

CREATE FUNCTION shop.catalog_inventory_native_measurement(value jsonb) RETURNS integer
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN trim_scale(value::numeric) = trunc(value::numeric) THEN value::numeric::integer END
$$;

CREATE FUNCTION shop.api_post_inventory_items(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item_id text;
    sku text;
    shelf jsonb;
    location text;
    locations text[] := '{}';
    stocked numeric;
    incoming numeric;
BEGIN
    IF coalesce(nullif(current_setting('shop.query', true), ''), '{}')::jsonb NOT IN
        ('{}'::jsonb, '{"fields":"*location_levels"}'::jsonb) THEN PERFORM shop.reject(400); END IF;
    IF body ?| ARRAY['id','unit_price','stock'] THEN
        RETURN shop.publish(t, who, rid, body);
    END IF;
    PERFORM shop.catalog_inventory_validate(body, true);
    sku := coalesce(body->>'sku', shop.uid('invitem_'));
    item_id := 'iitem_' || shop.pid(t, sku);

    INSERT INTO public.inventory_item AS i (id, sku, title, description, origin_country, hs_code, mid_code,
        material, unit_of_measure, weight, length, height, width, requires_shipping, metadata)
    VALUES (item_id, shop.pid(t, sku), body->>'title', body->>'description', body->>'origin_country',
        body->>'hs_code', body->>'mid_code', body->>'material', body->>'unit_of_measure',
        shop.catalog_inventory_native_measurement(body->'weight'), shop.catalog_inventory_native_measurement(body->'length'),
        shop.catalog_inventory_native_measurement(body->'height'), shop.catalog_inventory_native_measurement(body->'width'),
        coalesce((body->>'requires_shipping')::boolean, true),
        jsonb_build_object('bloodline', jsonb_build_object('tenant', t, 'external_id', sku),
            'document', body->'metadata', 'measurements', shop.catalog_inventory_measurements(body)))
    ON CONFLICT (id) DO UPDATE SET
        title = excluded.title, description = excluded.description, origin_country = excluded.origin_country,
        hs_code = excluded.hs_code, mid_code = excluded.mid_code, material = excluded.material,
        unit_of_measure = excluded.unit_of_measure, weight = excluded.weight, length = excluded.length,
        height = excluded.height, width = excluded.width, requires_shipping = excluded.requires_shipping,
        metadata = excluded.metadata, updated_at = now(), deleted_at = NULL
    WHERE i.deleted_at IS NOT NULL AND i.metadata#>>'{bloodline,tenant}' = t AND i.sku = excluded.sku;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    FOR shelf IN SELECT value FROM jsonb_array_elements(coalesce(body->'location_levels','[]'::jsonb)) LOOP
        IF jsonb_typeof(shelf) <> 'object'
           OR shelf - ARRAY['location_id','stocked_quantity','incoming_quantity'] <> '{}'
           OR jsonb_typeof(shelf->'location_id') IS DISTINCT FROM 'string'
           OR NOT shop.catalog_inventory_sku(shelf->>'location_id') THEN
            PERFORM shop.reject(400);
        END IF;
        stocked := shop.catalog_inventory_count(coalesce(shelf->'stocked_quantity','0'::jsonb), true, 0);
        incoming := shop.catalog_inventory_count(coalesce(shelf->'incoming_quantity','0'::jsonb), true, 0);
        location := shop.catalog_inventory_location(t, shelf->>'location_id');
        PERFORM FROM public.stock_location s WHERE s.id = location AND s.deleted_at IS NULL FOR SHARE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF location = ANY(locations) THEN PERFORM shop.reject(400); END IF;
        locations := array_append(locations, location);

        INSERT INTO public.inventory_level (id, inventory_item_id, location_id, stocked_quantity,
            incoming_quantity, raw_stocked_quantity, raw_reserved_quantity, raw_incoming_quantity)
        VALUES (shop.uid('ilevel_'), item_id, location, stocked, incoming,
            shop.raw(stocked), shop.raw(0), shop.raw(incoming));
    END LOOP;
    RETURN shop.api_get_inventory_items_one(t, who, sku, '', '', '{}');
END
$$;

CREATE FUNCTION shop.api_post_inventory_items_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item_id text;
    stock numeric;
BEGIN
    IF NOT shop.catalog_inventory_sku(rid) THEN PERFORM shop.reject(400); END IF;
    IF body ? 'stock' THEN
        IF body - 'stock' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
        stock := shop.catalog_inventory_count(body->'stock', false, 0);
    ELSE
        PERFORM shop.catalog_inventory_validate(body, false);
        IF NOT EXISTS (SELECT FROM jsonb_each(body) WHERE value <> 'null'::jsonb OR key = 'metadata') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    SELECT i.id INTO item_id FROM public.inventory_item i
    WHERE i.id = shop.catalog_inventory_id(t, rid) AND i.deleted_at IS NULL FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF stock IS NOT NULL THEN
        UPDATE public.inventory_level
        SET stocked_quantity = stock + reserved_quantity, raw_stocked_quantity = shop.raw(stock + reserved_quantity),
            updated_at = now()
        WHERE inventory_item_id = item_id AND location_id = 'loc_' || t AND deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF EXISTS (SELECT FROM public.product p WHERE p.id = shop.pid(t, rid) AND p.deleted_at IS NULL
                   AND p.metadata @> jsonb_build_object('tenant', t, 'external_id', rid)) THEN
            RETURN shop.product_get(t, who, rid, '{"storefront":false}');
        END IF;
        RETURN shop.api_get_inventory_items_one(t, who, rid, '', '', '{}');
    END IF;

    UPDATE public.inventory_item i SET
        title = coalesce(body->>'title', i.title), description = coalesce(body->>'description', i.description),
        origin_country = coalesce(body->>'origin_country', i.origin_country), hs_code = coalesce(body->>'hs_code', i.hs_code),
        mid_code = coalesce(body->>'mid_code', i.mid_code), material = coalesce(body->>'material', i.material),
        unit_of_measure = coalesce(body->>'unit_of_measure', i.unit_of_measure),
        weight = CASE WHEN body ? 'weight' THEN shop.catalog_inventory_native_measurement(body->'weight') ELSE i.weight END,
        length = CASE WHEN body ? 'length' THEN shop.catalog_inventory_native_measurement(body->'length') ELSE i.length END,
        height = CASE WHEN body ? 'height' THEN shop.catalog_inventory_native_measurement(body->'height') ELSE i.height END,
        width = CASE WHEN body ? 'width' THEN shop.catalog_inventory_native_measurement(body->'width') ELSE i.width END,
        requires_shipping = coalesce((body->>'requires_shipping')::boolean, i.requires_shipping),
        metadata = coalesce(i.metadata, '{}'::jsonb) || jsonb_build_object(
            'document', CASE WHEN body ? 'metadata' THEN body->'metadata' ELSE i.metadata->'document' END,
            'measurements', coalesce(i.metadata->'measurements', '{}'::jsonb) || shop.catalog_inventory_measurements(body)),
        updated_at = now()
    WHERE i.id = item_id;
    RETURN shop.api_get_inventory_items_one(t, who, rid, '', '', '{}');
END
$$;

CREATE FUNCTION shop.api_catalog_inventory_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item_id text;
BEGIN
    PERFORM FROM public.product p WHERE p.id = shop.pid(t, rid) AND p.deleted_at IS NULL
      AND p.metadata @> jsonb_build_object('tenant', t, 'external_id', rid) FOR UPDATE;
    IF FOUND THEN
        IF shop.catalog_inventory_id(t, rid) IS NULL THEN PERFORM shop.reject(404); END IF;
        PERFORM shop.api_catalog_delete(t, who, rid, '', '', '{}');
        RETURN jsonb_build_object('id', rid, 'object', 'inventory_item', 'deleted', true);
    END IF;

    SELECT i.id INTO item_id FROM public.inventory_item i
    WHERE i.id = shop.catalog_inventory_id(t, rid) AND i.deleted_at IS NULL FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    PERFORM l.id FROM public.inventory_level l
    WHERE l.inventory_item_id = item_id AND l.deleted_at IS NULL ORDER BY l.id FOR NO KEY UPDATE;
    IF EXISTS (SELECT FROM public.reservation_item r WHERE r.inventory_item_id = item_id
               AND r.deleted_at IS NULL AND r.metadata->>'kind' = 'shelf') THEN
        RAISE SQLSTATE 'BC432' USING MESSAGE = 'reserved';
    END IF;
    IF shop.active_order_stock(t, item_id)
       OR EXISTS (SELECT FROM public.reservation_item r WHERE r.inventory_item_id = item_id AND r.deleted_at IS NULL)
       OR EXISTS (SELECT FROM public.inventory_level l WHERE l.inventory_item_id = item_id
                  AND l.deleted_at IS NULL AND l.reserved_quantity > 0) THEN
        PERFORM shop.reject(409);
    END IF;

    UPDATE public.inventory_level SET deleted_at = now(), updated_at = now()
    WHERE inventory_item_id = item_id AND deleted_at IS NULL;
    -- Variant links are detached, not a reason to refuse: the variant keeps selling and
    -- Medusa drops the association so a replacement item can be linked afterwards.
    UPDATE public.product_variant_inventory_item vi SET deleted_at = now(), updated_at = now()
    WHERE vi.inventory_item_id = item_id AND vi.deleted_at IS NULL;
    UPDATE public.inventory_item SET deleted_at = now(), updated_at = now() WHERE id = item_id;
    RETURN jsonb_build_object('id', rid, 'object', 'inventory_item', 'deleted', true);
END
$$;

CREATE FUNCTION shop.catalog_reservation_document(held public.reservation_item, item jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', held.external_id, 'object', 'reservation',
        'quantity', trim_scale(held.quantity),
        'created_at', held.created_at) ||
        CASE WHEN held.metadata->>'kind' = 'counter' THEN
            jsonb_build_object('product_id', held.metadata->>'item')
        ELSE jsonb_build_object('inventory_item_id', held.metadata->>'item', 'location_id', held.metadata->>'location',
            'line_item_id', held.line_item_id, 'description', held.description, 'metadata', NULL,
            'updated_at', held.updated_at,
            'inventory_item', jsonb_build_object('id', item->'id', 'sku', item->'sku',
                'unit_of_measure', item->'unit_of_measure',
                'reserved_quantity', item->'reserved_quantity', 'stocked_quantity', item->'stocked_quantity'))
        END
$$;

CREATE FUNCTION shop.api_get_reservations(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    handle constant text := '^[a-z0-9][a-z0-9_-]{0,63}$';
    amount constant text := '^[0-9]{1,10}([.][0-9]{1,9})?$';
    phrasing constant text := '^[^[:cntrl:]]+$';
    weights constant text[] := ARRAY['quantity','quantity[$eq]','quantity[$gt]','quantity[$gte]',
        'quantity[$lt]','quantity[$lte]'];
    moments constant text[] := ARRAY['created_at[$eq]','created_at[$gt]','created_at[$gte]',
        'created_at[$lt]','created_at[$lte]'];
    allowed constant text[] := ARRAY['q','fields','id','inventory_item_id','location_id','line_item_id',
        'description','description[$ilike]','limit','offset'] || weights || moments;
    term text := body->>'q';
    partial text := body->>'description[$ilike]';
    ids text[] := shop.owner_filter(body, 'id', handle);
    items text[] := shop.owner_filter(body, 'inventory_item_id', handle);
    places text[] := shop.owner_filter(body, 'location_id', handle);
    marks text[] := shop.owner_filter(body, 'line_item_id', handle);
    notes text[] := shop.owner_filter(body, 'description', phrasing);
    equals numeric;
    above numeric;
    at_least numeric;
    under numeric;
    at_most numeric;
    page_limit integer;
    page_offset integer;
    bound text;
    raw text;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - allowed <> '{}'::jsonb
       OR (body ? 'fields' AND body->>'fields' IS DISTINCT FROM '+inventory_item.*') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'q' AND (jsonb_typeof(body->'q') <> 'string'
       OR coalesce(octet_length(term), 0) NOT BETWEEN 1 AND 128 OR term ~ '[[:cntrl:]]') THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM unnest(notes) note WHERE length(note) > 512) THEN PERFORM shop.reject(400); END IF;
    IF body ? 'description[$ilike]' AND (jsonb_typeof(body->'description[$ilike]') <> 'string'
       OR length(partial) > 512 OR partial !~ phrasing) THEN PERFORM shop.reject(400); END IF;
    IF body ? 'limit' AND coalesce(body->>'limit', '') !~ '^[0-9]{1,7}$'
       OR body ? 'offset' AND coalesce(body->>'offset', '') !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;
    FOREACH bound IN ARRAY weights LOOP
        IF body ? bound AND (jsonb_typeof(body->bound) <> 'string'
           OR coalesce(body->>bound, '') !~ amount) THEN PERFORM shop.reject(400); END IF;
    END LOOP;
    equals := coalesce(NULLIF(body->>'quantity', ''), NULLIF(body->>'quantity[$eq]', ''))::numeric;
    above := NULLIF(body->>'quantity[$gt]', '')::numeric;
    at_least := NULLIF(body->>'quantity[$gte]', '')::numeric;
    under := NULLIF(body->>'quantity[$lt]', '')::numeric;
    at_most := NULLIF(body->>'quantity[$lte]', '')::numeric;
    FOREACH bound IN ARRAY moments LOOP
        IF body ? bound THEN
            raw := body->>bound;
            IF jsonb_typeof(body->bound) IS DISTINCT FROM 'string' OR octet_length(raw) > 64
               OR raw COLLATE "C" !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:([0-5][0-9]|60)([.][0-9]+)?(Z|[-+]([01][0-5]|0[6-9]):[0-5][0-9])$' THEN
                PERFORM shop.reject(400);
            END IF;
            BEGIN
                PERFORM raw::timestamptz;
            EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN
                PERFORM shop.reject(400);
            END;
        END IF;
    END LOOP;

    WITH matched AS (
        SELECT r.id, r.external_id FROM public.reservation_item r
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
          AND (cardinality(ids) = 0 OR r.external_id = ANY(ids))
          AND (cardinality(items) = 0 OR coalesce(r.metadata->>'item', '') = ANY(items))
          AND (cardinality(places) = 0 OR coalesce(r.metadata->>'location', '') = ANY(places))
          AND (cardinality(marks) = 0 OR coalesce(r.line_item_id, '') = ANY(marks))
          AND (cardinality(notes) = 0 OR coalesce(r.description, '') = ANY(notes))
          AND (partial IS NULL OR coalesce(r.description, '') ILIKE partial)
          AND (equals IS NULL OR r.quantity = equals)
          AND (above IS NULL OR r.quantity > above)
          AND (at_least IS NULL OR r.quantity >= at_least)
          AND (under IS NULL OR r.quantity < under)
          AND (at_most IS NULL OR r.quantity <= at_most)
          AND (NOT body ? moments[1] OR r.created_at = (body->>moments[1])::timestamptz)
          AND (NOT body ? moments[2] OR r.created_at > (body->>moments[2])::timestamptz)
          AND (NOT body ? moments[3] OR r.created_at >= (body->>moments[3])::timestamptz)
          AND (NOT body ? moments[4] OR r.created_at < (body->>moments[4])::timestamptz)
          AND (NOT body ? moments[5] OR r.created_at <= (body->>moments[5])::timestamptz)
          AND (term IS NULL OR strpos(lower(coalesce(r.description, '')), lower(term)) > 0
             OR strpos(lower(coalesce(r.metadata->>'item', '')), lower(term)) > 0
             OR strpos(lower(coalesce(r.line_item_id, '')), lower(term)) > 0)
    ), page AS (
        SELECT matched.id, matched.external_id FROM matched ORDER BY matched.external_id, matched.id
        LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('reservations', coalesce(jsonb_agg(
        CASE WHEN held.metadata->>'kind' = 'counter' THEN shop.catalog_reservation_document(held, NULL)
        ELSE (shop.catalog_reservation_document(held, item.doc) - 'object') ||
            jsonb_build_object('inventory_item', (item.doc - ARRAY['object','location_levels']) ||
                jsonb_build_object('thumbnail', i.thumbnail)) END
        ORDER BY page.external_id, page.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matched), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page JOIN public.reservation_item held ON held.id = page.id
    JOIN public.inventory_item i ON i.id = held.inventory_item_id
    CROSS JOIN LATERAL (SELECT shop.catalog_inventory_document(t, held.metadata->>'item', i.id) AS doc) item;
    RETURN result;
END
$$;

CREATE FUNCTION shop.api_get_reservations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.reservation_item;
BEGIN
    SELECT r.* INTO held FROM public.reservation_item r
    WHERE r.id = 'rsv_' || shop.pid(t, rid) AND r.external_id = rid
      AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('reservation',
        shop.catalog_reservation_document(held, shop.catalog_inventory_document(t, held.metadata->>'item', held.inventory_item_id)));
END
$$;

CREATE FUNCTION shop.api_post_reservations(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    counter boolean := body ? 'product_id';
    reservation_id text := body->>'id';
    item_external text;
    item_id text;
    location_external text;
    physical_location text;
    wanted numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF coalesce(nullif(current_setting('shop.query', true), ''), '{}')::jsonb NOT IN
        ('{}'::jsonb, '{"fields":"*inventory_item.location_levels"}'::jsonb) THEN
        PERFORM shop.reject(400);
    END IF;
    IF counter THEN
        IF body - ARRAY['id','product_id','quantity'] <> '{}'
           OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
           OR jsonb_typeof(body->'product_id') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
        item_external := body->>'product_id';
        location_external := 'main';
        physical_location := 'loc_' || t;
    ELSE
        IF body - ARRAY['id','inventory_item_id','location_id','line_item_id','description','quantity'] <> '{}'
           OR jsonb_typeof(body->'inventory_item_id') IS DISTINCT FROM 'string'
           OR jsonb_typeof(body->'location_id') IS DISTINCT FROM 'string'
           OR body ? 'id' AND jsonb_typeof(body->'id') <> 'string'
           OR body ? 'line_item_id' AND (jsonb_typeof(body->'line_item_id') <> 'string'
               OR body->>'line_item_id' COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$')
           OR body ? 'description' AND (jsonb_typeof(body->'description') <> 'string'
               OR octet_length(body->>'description') NOT BETWEEN 1 AND 512) THEN PERFORM shop.reject(400); END IF;
        item_external := body->>'inventory_item_id';
        location_external := body->>'location_id';
        reservation_id := coalesce(reservation_id, shop.uid('res_'));
        physical_location := shop.catalog_inventory_location(t, location_external);
    END IF;
    IF reservation_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       OR item_external COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       OR location_external COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN PERFORM shop.reject(400); END IF;
    wanted := shop.catalog_inventory_count(body->'quantity', NOT counter, 0.000000001);

    PERFORM FROM public.product p WHERE p.id = shop.pid(t, item_external) AND p.deleted_at IS NULL
      AND p.metadata @> jsonb_build_object('tenant', t, 'external_id', item_external) FOR KEY SHARE;
    SELECT i.id INTO item_id FROM public.inventory_item i
    WHERE i.id = shop.catalog_inventory_id(t, item_external) AND i.deleted_at IS NULL FOR NO KEY UPDATE;
    IF NOT FOUND OR physical_location IS NULL THEN
        IF counter THEN PERFORM shop.reject(409); ELSE PERFORM shop.reject(404); END IF;
    END IF;

    INSERT INTO public.reservation_item AS r (id, external_id, inventory_item_id, location_id, quantity, raw_quantity,
        line_item_id, description, created_by, metadata)
    VALUES ('rsv_' || shop.pid(t, reservation_id), reservation_id, item_id, physical_location, wanted, shop.raw(wanted),
        body->>'line_item_id', body->>'description', who, jsonb_build_object('tenant', t,
            'item', item_external, 'location', location_external, 'kind', CASE WHEN counter THEN 'counter' ELSE 'shelf' END))
    ON CONFLICT (id) DO UPDATE SET inventory_item_id = excluded.inventory_item_id, location_id = excluded.location_id,
        quantity = excluded.quantity, raw_quantity = excluded.raw_quantity, line_item_id = excluded.line_item_id,
        description = excluded.description, created_by = excluded.created_by, metadata = excluded.metadata,
        created_at = now(), updated_at = now(), deleted_at = NULL
    WHERE r.deleted_at IS NOT NULL AND r.metadata->>'tenant' = t;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    UPDATE public.inventory_level l
    SET reserved_quantity = l.reserved_quantity + wanted,
        raw_reserved_quantity = shop.raw(l.reserved_quantity + wanted), updated_at = now()
    WHERE l.inventory_item_id = item_id AND l.location_id = physical_location AND l.deleted_at IS NULL
      AND l.stocked_quantity - l.reserved_quantity >= wanted;
    IF NOT FOUND THEN
        IF NOT counter AND NOT EXISTS (SELECT FROM public.inventory_level l WHERE l.inventory_item_id = item_id
            AND l.location_id = physical_location AND l.deleted_at IS NULL) THEN PERFORM shop.reject(404); END IF;
        IF NOT counter THEN
            RAISE EXCEPTION 'Not enough stock available for item % at location %', item_external, location_external USING ERRCODE = 'BC431';
        END IF;
        PERFORM shop.reject(409);
    END IF;
    RETURN shop.api_get_reservations_one(t, who, reservation_id, '', '', '{}');
END
$$;

CREATE FUNCTION shop.catalog_reservation_lock(t text, rid text) RETURNS public.reservation_item
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.reservation_item;
BEGIN
    SELECT r.* INTO held FROM public.reservation_item r
    WHERE r.id = 'rsv_' || shop.pid(t, rid) AND r.external_id = rid
      AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF held.metadata ? 'order' THEN PERFORM shop.reject(409); END IF;
    RETURN held;
END
$$;

CREATE FUNCTION shop.catalog_reservation_move(held public.reservation_item, wanted numeric) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change numeric := wanted - held.quantity;
BEGIN
    UPDATE public.inventory_level l SET reserved_quantity = l.reserved_quantity + change,
        raw_reserved_quantity = shop.raw(l.reserved_quantity + change), updated_at = now()
    WHERE l.inventory_item_id = held.inventory_item_id AND l.location_id = held.location_id
      AND l.deleted_at IS NULL AND l.reserved_quantity + change BETWEEN 0 AND l.stocked_quantity;
    IF NOT FOUND AND change > 0 AND held.metadata->>'kind' = 'shelf' THEN
        RAISE EXCEPTION 'Not enough stock available for item % at location %',
            held.metadata->>'item', held.metadata->>'location' USING ERRCODE = 'BC431';
    END IF;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
END
$$;

CREATE FUNCTION shop.api_levelbatch_post_reservations_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.reservation_item;
    counter boolean;
    wanted numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'
       OR body - ARRAY['quantity','description'] <> '{}'
       OR body ? 'description' AND (jsonb_typeof(body->'description') <> 'string'
           OR octet_length(body->>'description') NOT BETWEEN 1 AND 512) THEN PERFORM shop.reject(400); END IF;
    IF body ? 'quantity' THEN PERFORM shop.catalog_inventory_count(body->'quantity', true, 0.000000001); END IF;

    held := shop.catalog_reservation_lock(t, rid);
    counter := held.metadata->>'kind' = 'counter';
    IF counter AND body ? 'description' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'quantity' THEN
        wanted := shop.catalog_inventory_count(body->'quantity', NOT counter, 0.000000001);
        IF wanted <> held.quantity THEN PERFORM shop.catalog_reservation_move(held, wanted); END IF;
    END IF;

    UPDATE public.reservation_item r SET quantity = coalesce(wanted, held.quantity),
        raw_quantity = shop.raw(coalesce(wanted, held.quantity)),
        description = coalesce(body->>'description', held.description), updated_at = now()
    WHERE r.id = held.id;
    RETURN shop.api_get_reservations_one(t, who, rid, '', '', '{}');
END
$$;

CREATE FUNCTION shop.api_delete_reservations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.reservation_item := shop.catalog_reservation_lock(t, rid);
    doc jsonb;
BEGIN
    PERFORM shop.catalog_reservation_move(held, 0);
    UPDATE public.reservation_item SET deleted_at = now(), updated_at = now() WHERE id = held.id;
    doc := shop.catalog_reservation_document(held, NULL) - ARRAY['inventory_item','updated_at','metadata'];
    RETURN doc || jsonb_build_object('object', 'reservation', 'deleted', true,
        'reservation', doc || jsonb_build_object('restored', true));
END
$$;

GRANT SELECT, UPDATE (updated_at) ON public.stock_location TO shop;
GRANT UPDATE (title, description, origin_country, hs_code, mid_code, material, unit_of_measure,
    weight, length, height, width, requires_shipping, metadata, updated_at, deleted_at) ON public.inventory_item TO shop;
GRANT UPDATE (reserved_quantity, raw_reserved_quantity, deleted_at) ON public.inventory_level TO shop;
GRANT SELECT, INSERT ON public.reservation_item TO shop;
GRANT UPDATE (inventory_item_id, location_id, quantity, raw_quantity, line_item_id, description,
    created_by, metadata, created_at, updated_at, deleted_at) ON public.reservation_item TO shop;
