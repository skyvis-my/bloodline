CREATE FUNCTION shop.ship(rid text, next_status text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    dispatch_id text := 'ful_' || rid;
    placed public."order";
    stock_location text;
BEGIN
    IF next_status IS NULL OR next_status NOT IN ('shipped', 'delivered') THEN
        RETURN;
    END IF;

    -- The transition command holds the order lock throughout dispatch.
    SELECT o.* INTO STRICT placed
    FROM public."order" AS o WHERE o.id = rid AND o.deleted_at IS NULL;
    stock_location := 'loc_' || (placed.metadata->>'tenant');

    IF next_status = 'shipped' THEN
        IF placed.metadata @> '{"stock_reserved":true}' THEN
            -- A whole-order dispatch has one warehouse. Use split fulfillment for multiple sites.
            SELECT coalesce(min(x.location_id), stock_location) INTO stock_location
            FROM jsonb_to_recordset(placed.metadata->'checkout_inventory') AS x(location_id text)
            HAVING count(DISTINCT x.location_id) <= 1;
            IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
        END IF;
        INSERT INTO public.fulfillment (id, location_id, provider_id, shipped_at, metadata)
        SELECT dispatch_id, stock_location, 'manual_manual', now(),
               jsonb_build_object('version', 1, 'shipments', '[]'::jsonb, 'items',
                   jsonb_agg(jsonb_build_object('item_id', coalesce(p.metadata->>'external_id', line.id),
                       'quantity', trim_scale(item.quantity)) ORDER BY line.id))
        FROM public.order_item item
        JOIN public.order_line_item line ON line.id = item.item_id AND line.deleted_at IS NULL
        LEFT JOIN public.product p ON p.id = line.product_id
        WHERE item.order_id = rid AND item.version = placed.version AND item.deleted_at IS NULL;
        INSERT INTO public.order_fulfillment (id, order_id, fulfillment_id)
        VALUES ('oful_' || rid, rid, dispatch_id);
        INSERT INTO public.fulfillment_item (
            id, title, sku, barcode, quantity, raw_quantity,
            line_item_id, inventory_item_id, fulfillment_id
        )
        SELECT shop.uid('fitem_'), line.title, coalesce(line.variant_sku, line.product_id, ''),
               coalesce(line.variant_barcode, ''), coalesce(stock.required, item.quantity),
               shop.raw(coalesce(stock.required, item.quantity)), line.id, stock.item_id, dispatch_id
        FROM public.order_item AS item
        JOIN public.order_line_item AS line ON line.id = item.item_id AND line.deleted_at IS NULL
        LEFT JOIN shop.order_components(placed) stock ON stock.line_id = line.id
        WHERE item.order_id = rid AND item.version = placed.version AND item.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Missing order lines for fulfillment';
        END IF;
        PERFORM shop.settle_holds(placed, dispatch_id);
    ELSE
        UPDATE public.fulfillment
        SET delivered_at = now(), updated_at = now()
        WHERE id = dispatch_id AND deleted_at IS NULL AND canceled_at IS NULL
          AND shipped_at IS NOT NULL AND delivered_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Missing shipment for delivery';
        END IF;
    END IF;

    UPDATE public.order_item AS item
    SET fulfilled_quantity = item.quantity, raw_fulfilled_quantity = item.raw_quantity,
        shipped_quantity = item.quantity, raw_shipped_quantity = item.raw_quantity,
        delivered_quantity = CASE WHEN next_status = 'delivered' THEN item.quantity ELSE 0 END,
        raw_delivered_quantity = CASE WHEN next_status = 'delivered' THEN item.raw_quantity ELSE shop.raw(0) END,
        updated_at = now()
    WHERE item.order_id = rid AND item.version = placed.version AND item.deleted_at IS NULL;
END;
$$;
