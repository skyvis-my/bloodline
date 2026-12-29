CREATE FUNCTION shop.fulfill(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    next_status text := body->>'status';
    previous_status text;
    demand record;
    stock public.inventory_level;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR jsonb_typeof(body->'status') IS DISTINCT FROM 'string'
       OR body - 'status' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    previous_status := placed.metadata->>'status';
    IF ((previous_status = 'placed' AND next_status IN ('shipped', 'cancelled'))
        OR (previous_status = 'shipped' AND next_status = 'delivered')) IS NOT TRUE THEN
        PERFORM shop.reject(409);
    END IF;
    IF next_status = 'cancelled' AND shop.external_payment_session(placed.id, true) THEN
        PERFORM shop.reject(409);
    END IF;

    -- The whole-order path must never overwrite item-level dispatch counters.
    -- Both paths hold the same order lock before inspecting active links.
    IF previous_status = 'placed' AND EXISTS (
        SELECT FROM public.order_fulfillment link
        JOIN public.fulfillment f ON f.id = link.fulfillment_id
        WHERE link.order_id = rid AND link.deleted_at IS NULL
          AND f.canceled_at IS NULL AND f.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;
    IF next_status = 'delivered' AND NOT EXISTS (
        SELECT FROM public.order_fulfillment link
        JOIN public.fulfillment f ON f.id = link.fulfillment_id
        WHERE link.order_id = rid AND link.deleted_at IS NULL
          AND f.id = 'ful_' || rid AND f.shipped_at IS NOT NULL AND f.delivered_at IS NULL
          AND f.canceled_at IS NULL AND f.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    IF previous_status = 'placed' THEN
        -- Restore only the stock checkout consumed, even if a bundle changed since purchase.
        FOR demand IN
            SELECT used.level_id, used.item_id, sum(used.consumed) AS quantity
            FROM shop.order_stock(placed) used
            WHERE used.consumed > 0
            GROUP BY used.level_id, used.item_id
            ORDER BY used.level_id COLLATE "C"
        LOOP
            SELECT level.* INTO stock FROM public.inventory_level level
            JOIN public.stock_location l ON l.id = level.location_id AND shop.catalog_location_owned(l, t)
            WHERE level.id = demand.level_id AND level.inventory_item_id = demand.item_id
              AND level.deleted_at IS NULL
            FOR UPDATE OF level;
            IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

            IF next_status = 'cancelled' THEN
                IF stock.stocked_quantity > 9223372036854775807 - demand.quantity THEN
                    PERFORM shop.reject(409);
                END IF;
                UPDATE public.inventory_level
                SET stocked_quantity = stock.stocked_quantity + demand.quantity,
                    raw_stocked_quantity = shop.raw(stock.stocked_quantity + demand.quantity),
                    updated_at = now()
                WHERE id = stock.id;
            ELSIF stock.stocked_quantity < stock.reserved_quantity THEN
                PERFORM shop.reject(409);
            END IF;
        END LOOP;
    END IF;

    UPDATE public."order" o
    SET status = (CASE next_status WHEN 'shipped' THEN 'pending'
                                   WHEN 'delivered' THEN 'completed'
                                   WHEN 'cancelled' THEN 'canceled' END)::public.order_status_enum,
        metadata = placed.metadata || jsonb_build_object('status', next_status),
        canceled_at = CASE WHEN next_status = 'cancelled' THEN now() END,
        updated_at = now()
    WHERE o.id = rid;

    IF next_status IN ('shipped', 'delivered') THEN
        PERFORM shop.ship(rid, next_status);
    END IF;
    PERFORM shop.event(t, who, rid, 'order.' || next_status);
    RETURN shop.order_get(t, who, rid, '{"admin":true}');
END;
$$;
