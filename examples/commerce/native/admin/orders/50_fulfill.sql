GRANT SELECT ON public.order_fulfillment, public.fulfillment_item,
    public.stock_location, public.fulfillment_provider, public.location_fulfillment_provider TO shop;
GRANT SELECT, INSERT ON public.fulfillment_label TO shop;
GRANT UPDATE (metadata, shipped_at, marked_shipped_by, canceled_at) ON public.fulfillment TO shop;

CREATE FUNCTION shop.fulfilladmin_order(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END;
$$;

CREATE FUNCTION shop.fulfilladmin_document(f public.fulfillment, oid text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', f.id, 'order_id', oid, 'location_id', coalesce(f.metadata->>'location_id', f.location_id),
        'provider_id', coalesce(f.metadata->>'provider_id', f.provider_id),
        'status', CASE WHEN f.canceled_at IS NOT NULL THEN 'cancelled'
                       WHEN f.delivered_at IS NOT NULL THEN 'delivered'
                       WHEN f.shipped_at IS NOT NULL THEN 'shipped' ELSE 'pending' END,
        'items', coalesce(f.metadata->'items', (
            SELECT coalesce(jsonb_agg(jsonb_build_object('item_id',
                coalesce(p.metadata->>'external_id', i.line_item_id),
                'quantity', trim_scale(i.quantity)) ORDER BY i.id), '[]'::jsonb)
            FROM public.fulfillment_item i
            LEFT JOIN public.order_line_item l ON l.id = i.line_item_id
            LEFT JOIN public.product p ON p.id = l.product_id
            WHERE i.fulfillment_id = f.id AND i.deleted_at IS NULL
        )),
        'shipments', (
            SELECT coalesce(jsonb_agg(
                (parcel.doc - 'label_ids') || jsonb_build_object('labels', (
                    SELECT coalesce(jsonb_agg(jsonb_build_object(
                        'tracking_number', label.tracking_number, 'tracking_url', label.tracking_url,
                        'label_url', label.label_url) ORDER BY ids.ordinal), '[]'::jsonb)
                    FROM jsonb_array_elements_text(parcel.doc->'label_ids') WITH ORDINALITY ids(id, ordinal)
                    JOIN public.fulfillment_label label ON label.id = ids.id
                    WHERE label.fulfillment_id = f.id AND label.deleted_at IS NULL
                )) ORDER BY parcel.ordinal
            ), '[]'::jsonb)
            FROM jsonb_array_elements(f.metadata->'shipments') WITH ORDINALITY parcel(doc, ordinal)
        ),
        'version', coalesce(f.metadata->'version', '1'::jsonb), 'created_by', f.created_by,
        'shipped_by', f.marked_shipped_by, 'delivered_by', f.metadata->>'delivered_by',
        'canceled_by', f.metadata->>'canceled_by', 'created_at', f.created_at,
        'shipped_at', f.shipped_at, 'delivered_at', f.delivered_at, 'canceled_at', f.canceled_at
    );
$$;

CREATE FUNCTION shop.fulfilladmin_create(t text, who text, order_path text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    oid text := coalesce(nullif(order_path, ''), body->>'order_id');
    option_key text := body->>'shipping_option_id';
    location_key text := body->>'location_id';
    provider_key text := body->>'provider_id';
    items jsonb := body->'items';
    dispatch_id text := shop.uid('fulfil_');
    placed public."order";
    location public.stock_location;
    carrier public.fulfillment_provider;
    item jsonb;
    line record;
    known boolean;
    requested numeric;
    assigned numeric;
BEGIN
    IF order_path <> '' AND body ? 'shipping_option_id' THEN
        IF body ? 'provider_id' OR jsonb_typeof(body->'shipping_option_id') <> 'string' THEN
            PERFORM shop.reject(400);
        END IF;
        SELECT opt.provider_id INTO provider_key FROM public.shipping_option opt
        JOIN public.service_zone z ON z.id=opt.service_zone_id AND z.deleted_at IS NULL
        JOIN public.location_fulfillment_set link ON link.fulfillment_set_id=z.fulfillment_set_id
            AND link.deleted_at IS NULL AND link.stock_location_id=shop.catalog_location_key(t,location_key)
        WHERE opt.id=shop.pid(t,option_key) AND opt.deleted_at IS NULL AND opt.metadata->>'tenant'=t;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        body := (body - 'shipping_option_id') || jsonb_build_object('provider_id',provider_key);
    ELSIF order_path <> '' AND NOT body ? 'provider_id' AND location_key IS NOT NULL THEN
        -- Infer only when a single enabled provider serves the selected location.
        SELECT min(p.id) INTO provider_key FROM public.location_fulfillment_provider link
        JOIN public.fulfillment_provider p ON p.id=link.fulfillment_provider_id
        WHERE link.stock_location_id=shop.catalog_location_key(t,location_key)
          AND link.deleted_at IS NULL AND p.deleted_at IS NULL AND p.is_enabled
        HAVING count(DISTINCT p.id)=1;
        IF provider_key IS NOT NULL THEN body:=body || jsonb_build_object('provider_id',provider_key); END IF;
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['items', 'location_id', 'provider_id', 'order_id'] <> '{}'::jsonb
       OR (order_path = '' AND jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string')
       OR (order_path <> '' AND body ? 'order_id')
       OR jsonb_typeof(body->'location_id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'provider_id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(items) IS DISTINCT FROM 'array'
       OR oid IN ('-', '_') OR location_key IN ('-', '_') OR provider_key IN ('-', '_')
       OR oid COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR location_key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR provider_key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(items) NOT BETWEEN 1 AND 20 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(item) IS DISTINCT FROM 'object'
           OR item - ARRAY['id', 'quantity'] <> '{}'::jsonb
           OR jsonb_typeof(item->'id') IS DISTINCT FROM 'string'
           OR item->>'id' IN ('-', '_')
           OR (item->>'id') COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
           OR jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number'
           OR item->>'quantity' !~ '^[1-9][0-9]?$' THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
    IF EXISTS (
        SELECT value->>'id' FROM jsonb_array_elements(items)
        GROUP BY value->>'id' HAVING count(*) > 1
    ) THEN PERFORM shop.reject(400); END IF;

    placed := shop.fulfilladmin_order(t, oid);
    IF (placed.metadata->>'status' IN ('placed', 'shipped')) IS NOT TRUE THEN
        PERFORM shop.reject(409);
    END IF;
    PERFORM shop.place_order_require_dispatch(t, oid);

    SELECT l.* INTO location FROM public.stock_location l
    WHERE l.deleted_at IS NULL AND (
        (l.metadata->>'tenant' IS NULL AND l.id = 'loc_' || t AND l.id = location_key AND t IN ('demo', 'second'))
        OR (l.metadata->>'tenant' = t AND l.id = shop.pid(t, location_key))
    )
    ORDER BY (l.id = location_key) DESC, l.id LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    SELECT p.* INTO carrier FROM public.fulfillment_provider p
    WHERE p.deleted_at IS NULL AND p.id = provider_key;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF NOT carrier.is_enabled OR NOT (
        -- The native seed predates location/provider links. Respect an explicit unlink.
        (location.id = 'loc_' || t AND t IN ('demo', 'second') AND location.metadata->>'tenant' IS NULL
            AND carrier.id = 'manual_manual' AND NOT EXISTS (
                SELECT FROM public.location_fulfillment_provider history
                WHERE history.stock_location_id = location.id AND history.fulfillment_provider_id = carrier.id
            ))
        OR EXISTS (
            SELECT FROM public.location_fulfillment_provider link
            WHERE link.stock_location_id = location.id AND link.fulfillment_provider_id = carrier.id
              AND link.deleted_at IS NULL
        )
    ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.fulfillment (id, location_id, provider_id, shipping_option_id, created_by, metadata)
    VALUES (dispatch_id, location.id, carrier.id, CASE WHEN option_key IS NOT NULL THEN shop.pid(t,option_key) END, who, jsonb_build_object(
        'version', 1, 'location_id', location_key, 'provider_id', provider_key,
        'items', (SELECT jsonb_agg(jsonb_build_object('item_id', value->>'id',
                  'quantity', value->'quantity') ORDER BY value->>'id') FROM jsonb_array_elements(items)),
        'shipments', '[]'::jsonb
    ));
    INSERT INTO public.order_fulfillment (id, order_id, fulfillment_id)
    VALUES (shop.uid('oful_'), oid, dispatch_id);

    -- All fulfillment mutations acquire the order lock before reading or changing line quantities.
    FOR item IN SELECT value FROM jsonb_array_elements(items) ORDER BY value->>'id' LOOP
        known := false;
        requested := (item->>'quantity')::numeric;
        FOR line IN
            SELECT i.id AS totals_id, i.quantity AS ordered, i.quantity - i.fulfilled_quantity AS available,
                   l.id, l.title, l.variant_sku, l.variant_barcode, l.product_id
            FROM public.order_item i
            JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
            LEFT JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
            WHERE i.order_id = oid AND i.version = placed.version AND i.deleted_at IS NULL
              AND ((l.id = item->>'id') OR p.metadata->>'external_id' = item->>'id')
            ORDER BY l.id
        LOOP
            known := true;
            assigned := least(requested, line.available);
            CONTINUE WHEN assigned <= 0;
            INSERT INTO public.fulfillment_item (
                id, title, sku, barcode, quantity, raw_quantity, line_item_id, inventory_item_id, fulfillment_id
            )
            SELECT shop.uid('fitem_'), line.title, coalesce(line.variant_sku, line.product_id, ''),
                   coalesce(line.variant_barcode, ''), component.quantity, shop.raw(component.quantity),
                   line.id, stock.item_id, dispatch_id
            FROM (SELECT 1) base
            LEFT JOIN shop.order_components(placed) stock ON stock.line_id = line.id
            CROSS JOIN LATERAL (
                SELECT coalesce(assigned * stock.required / line.ordered, assigned) AS quantity
            ) component;
            UPDATE public.order_item i
            SET fulfilled_quantity = i.fulfilled_quantity + assigned,
                raw_fulfilled_quantity = shop.raw(i.fulfilled_quantity + assigned), updated_at = now()
            WHERE i.id = line.totals_id;
            requested := requested - assigned;
            EXIT WHEN requested = 0;
        END LOOP;
        IF NOT known THEN PERFORM shop.reject(404); END IF;
        IF requested <> 0 THEN PERFORM shop.reject(409); END IF;
    END LOOP;

    IF order_path = '' THEN
        RETURN (SELECT jsonb_build_object('fulfillment', shop.fulfilladmin_document(f, oid))
                FROM public.fulfillment f WHERE f.id = dispatch_id);
    END IF;
    RETURN shop.order_get(t, who, oid, '{"admin":true}');
END;
$$;

CREATE FUNCTION shop.fulfilladmin_transition(t text, who text, order_path text, dispatch_id text,
    action text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    oid text;
    placed public."order";
    dispatch public.fulfillment;
    shipment_id text;
    labels jsonb := body->'labels';
    label jsonb;
    link_ids jsonb;
    next_version integer;
    first_shipment boolean;
    stock record;
BEGIN
    IF dispatch_id COLLATE "C" !~ '^fulfil_[0-9a-f]{32}$' THEN PERFORM shop.reject(404); END IF;
    IF action = 'ship' THEN
        IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - 'labels' <> '{}'::jsonb
           OR jsonb_typeof(labels) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(labels) > 8 THEN PERFORM shop.reject(400); END IF;
        FOR label IN SELECT value FROM jsonb_array_elements(labels) LOOP
            IF jsonb_typeof(label) IS DISTINCT FROM 'object'
               OR label - ARRAY['tracking_number','tracking_url','label_url'] <> '{}'::jsonb
               OR jsonb_typeof(label->'tracking_number') IS DISTINCT FROM 'string'
               OR jsonb_typeof(label->'tracking_url') IS DISTINCT FROM 'string'
               OR jsonb_typeof(label->'label_url') IS DISTINCT FROM 'string'
               OR octet_length(label->>'tracking_number') > 256
               OR label->>'tracking_number' !~ '[^[:space:]]'
               OR octet_length(label->>'tracking_url') > 512
               OR octet_length(label->>'label_url') > 512
               OR label->>'tracking_url' !~ '^https?://[^[:space:][:cntrl:]]*$'
               OR label->>'label_url' !~ '^https?://[^[:space:][:cntrl:]]*$' THEN
                PERFORM shop.reject(400);
            END IF;
        END LOOP;
    ELSIF body IS DISTINCT FROM '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.id INTO oid
    FROM public.order_fulfillment link
    JOIN public."order" o ON o.id = link.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND o.metadata->>'tenant' = t
    WHERE link.fulfillment_id = dispatch_id AND link.deleted_at IS NULL
      AND (order_path = '' OR o.id = order_path);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    placed := shop.fulfilladmin_order(t, oid);
    SELECT f.* INTO dispatch
    FROM public.order_fulfillment link
    JOIN public.fulfillment f ON f.id = link.fulfillment_id AND f.deleted_at IS NULL
    WHERE link.fulfillment_id = dispatch_id AND link.order_id = oid AND link.deleted_at IS NULL
    FOR UPDATE OF f;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF dispatch.canceled_at IS NOT NULL OR dispatch.delivered_at IS NOT NULL
       OR (action = 'cancel' AND dispatch.shipped_at IS NOT NULL)
       OR (action = 'ship' AND (placed.metadata->>'status' IN ('placed', 'shipped')) IS NOT TRUE)
       OR (action = 'deliver' AND (dispatch.shipped_at IS NULL OR placed.metadata->>'status' IS DISTINCT FROM 'shipped'))
       OR action NOT IN ('cancel', 'ship', 'deliver') THEN
        PERFORM shop.reject(409);
    END IF;

    first_shipment := dispatch.shipped_at IS NULL;
    next_version := coalesce((dispatch.metadata->>'version')::integer, 1) + 1;
    IF action = 'ship' THEN
        -- Checkout already deducted the purchased quantity. Verify active holds without
        -- deducting it again, taking locks in the same stock order as checkout.
        FOR stock IN
            SELECT level.stocked_quantity, level.reserved_quantity
            FROM public.inventory_level level
            WHERE level.location_id = dispatch.location_id AND level.deleted_at IS NULL
              AND EXISTS (
                  SELECT FROM public.fulfillment_item item
                  WHERE item.fulfillment_id = dispatch_id AND item.deleted_at IS NULL
                    AND item.inventory_item_id = level.inventory_item_id
              )
            ORDER BY level.id COLLATE "C" FOR UPDATE OF level
        LOOP
            IF stock.stocked_quantity < stock.reserved_quantity THEN PERFORM shop.reject(409); END IF;
        END LOOP;
        shipment_id := shop.uid('ship_');
        INSERT INTO public.fulfillment_label (id, tracking_number, tracking_url, label_url, fulfillment_id)
        SELECT shipment_id || '_' || ordinal, doc->>'tracking_number', doc->>'tracking_url',
               doc->>'label_url', dispatch_id
        FROM jsonb_array_elements(labels) WITH ORDINALITY entries(doc, ordinal);
        SELECT coalesce(jsonb_agg(shipment_id || '_' || ordinal ORDER BY ordinal), '[]'::jsonb)
        INTO link_ids FROM jsonb_array_elements(labels) WITH ORDINALITY entries(doc, ordinal);
        UPDATE public.fulfillment f
        SET shipped_at = coalesce(f.shipped_at, now()), marked_shipped_by = who, updated_at = now(),
            metadata = dispatch.metadata || jsonb_build_object('version', next_version, 'shipments',
                (dispatch.metadata->'shipments') || jsonb_build_object('id', shipment_id,
                    'label_ids', link_ids, 'created_by', who, 'created_at', now()))
        WHERE f.id = dispatch_id RETURNING f.* INTO dispatch;
    ELSIF action = 'deliver' THEN
        UPDATE public.fulfillment f
        SET delivered_at = now(), updated_at = now(),
            metadata = dispatch.metadata || jsonb_build_object('version', next_version, 'delivered_by', who)
        WHERE f.id = dispatch_id RETURNING f.* INTO dispatch;
    ELSE
        UPDATE public.fulfillment f
        SET canceled_at = now(), updated_at = now(),
            metadata = dispatch.metadata || jsonb_build_object('version', next_version, 'canceled_by', who)
        WHERE f.id = dispatch_id RETURNING f.* INTO dispatch;
    END IF;

    IF action <> 'ship' OR first_shipment THEN
        UPDATE public.order_item i
        SET fulfilled_quantity = i.fulfilled_quantity - CASE WHEN action = 'cancel' THEN used.units ELSE 0 END,
            raw_fulfilled_quantity = shop.raw(i.fulfilled_quantity - CASE WHEN action = 'cancel' THEN used.units ELSE 0 END),
            shipped_quantity = i.shipped_quantity + CASE WHEN action = 'ship' THEN used.units ELSE 0 END,
            raw_shipped_quantity = shop.raw(i.shipped_quantity + CASE WHEN action = 'ship' THEN used.units ELSE 0 END),
            delivered_quantity = i.delivered_quantity + CASE WHEN action = 'deliver' THEN used.units ELSE 0 END,
            raw_delivered_quantity = shop.raw(i.delivered_quantity + CASE WHEN action = 'deliver' THEN used.units ELSE 0 END),
            updated_at = now()
        FROM (
            SELECT components.line_item_id,
                   max(coalesce(components.quantity * orders.quantity / original.required, components.quantity)) AS units
            FROM (
                SELECT line_item_id, inventory_item_id, sum(quantity) AS quantity
                FROM public.fulfillment_item
                WHERE fulfillment_id = dispatch_id AND deleted_at IS NULL
                GROUP BY line_item_id, inventory_item_id
            ) components
            JOIN public.order_item orders ON orders.item_id = components.line_item_id
                AND orders.order_id = oid AND orders.version = placed.version AND orders.deleted_at IS NULL
            LEFT JOIN shop.order_components(placed) original ON original.line_id = components.line_item_id
                AND original.item_id = components.inventory_item_id
            GROUP BY components.line_item_id
        ) used
        WHERE i.order_id = oid AND i.version = placed.version
          AND i.item_id = used.line_item_id AND i.deleted_at IS NULL;
    END IF;

    IF action = 'ship' AND first_shipment THEN
        PERFORM shop.settle_holds(placed, dispatch_id);
        PERFORM shop.place_order_record(t, oid, 'fulfillment', 'created', dispatch_id);
    END IF;
    IF action = 'ship' AND placed.metadata->>'status' = 'placed' THEN
        UPDATE public."order" o SET status = 'pending', updated_at = now(),
            metadata = placed.metadata || '{"status":"shipped"}'::jsonb
        WHERE o.id = oid;
        PERFORM shop.event(t, who, oid, 'order.shipped');
    ELSIF action = 'deliver' AND NOT EXISTS (
        SELECT FROM public.order_item i
        WHERE i.order_id = oid AND i.version = placed.version AND i.deleted_at IS NULL
          AND i.delivered_quantity < i.quantity
    ) AND NOT EXISTS (
        SELECT FROM public.order_fulfillment link
        JOIN public.fulfillment f ON f.id = link.fulfillment_id AND f.deleted_at IS NULL
        WHERE link.order_id = oid AND link.deleted_at IS NULL AND f.canceled_at IS NULL AND f.delivered_at IS NULL
    ) THEN
        UPDATE public."order" o SET status = 'completed', updated_at = now(),
            metadata = placed.metadata || '{"status":"delivered"}'::jsonb
        WHERE o.id = oid;
        PERFORM shop.place_order_record(t, oid, 'fulfillment', 'confirmed', dispatch_id);
        PERFORM shop.event(t, who, oid, 'order.delivered');
    END IF;
    RETURN jsonb_build_object('fulfillment', shop.fulfilladmin_document(dispatch, oid));
END;
$$;

CREATE FUNCTION shop.api_fulfilladmin_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_create(t, who, '', body);
$$;

CREATE FUNCTION shop.api_fulfilladmin_order_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_create(t, who, rid, body);
$$;

CREATE FUNCTION shop.api_fulfilladmin_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_transition(t, who, '', rid, 'cancel', body);
$$;

CREATE FUNCTION shop.api_fulfilladmin_order_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_transition(t, who, rid, sub_id, 'cancel', body);
$$;

CREATE FUNCTION shop.api_fulfilladmin_shipment(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_transition(t, who, '', rid, 'ship', body);
$$;

CREATE FUNCTION shop.api_fulfilladmin_order_shipment(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_transition(t, who, rid, sub_id, 'ship', body);
$$;

CREATE FUNCTION shop.api_fulfilladmin_order_deliver(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.fulfilladmin_transition(t, who, rid, sub_id, 'deliver', body);
$$;
