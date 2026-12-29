-- Run after the native checkout study on a freshly seeded database.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
DECLARE
    expected record;
    trial_order_id text;
    shipment_id text;
    dispatched_quantity numeric;
    event_audit text[];
    trial_placed_at timestamptz;
    trial_shipped_at timestamptz;
    trial_delivered_at timestamptz;
    trial_canceled_at timestamptz;
BEGIN
    IF NOT EXISTS (SELECT FROM shop.placements WHERE last_value = 4 AND is_called)
       OR NOT EXISTS (SELECT FROM shop.captures WHERE last_value = 2 AND is_called) THEN
        RAISE EXCEPTION 'Expected four placement attempts and two capture attempts, including the injected faults';
    END IF;

    IF NOT (
        SELECT count(*) = 6 AND count(DISTINCT (data->>'seq')::bigint) = 6
           AND bool_and((data->>'seq')::bigint > 0)
        FROM public.notification WHERE channel = 'shop.outbox' AND resource_type = 'order'
    ) THEN
        RAISE EXCEPTION 'Expected six lifecycle events with distinct sequence numbers';
    END IF;

    IF (SELECT count(*) FROM critical.tasks WHERE tenant='demo' AND stream='event:inventory-webhook'
        AND payload->>'order_id'='tea' AND state='ready') <> 2 THEN
        RAISE EXCEPTION 'Expected one webhook for each committed restock, excluding retries';
    END IF;

    IF (SELECT count(*) FROM public.order_fulfillment) <> 1
       OR (SELECT count(*) FROM public.fulfillment) <> 1
       OR (SELECT count(*) FROM public.fulfillment_item) <> 1 THEN
        RAISE EXCEPTION 'Expected one fulfillment, one linked order and one fulfillment item';
    END IF;

    FOR expected IN
        SELECT * FROM (VALUES
            ('place-tea', NULL, 'delivered', 'completed', 'tea', 2,
                ARRAY['order.placed:alice', 'order.shipped:admin', 'order.delivered:admin']),
            ('recover-tea', NULL, 'placed', 'pending', 'tea', 2,
                ARRAY['order.placed:alice']),
            ('last-a', 'last-b', 'cancelled', 'canceled', 'mug', 1,
                ARRAY['order.placed:alice', 'order.cancelled:admin'])
        ) AS cases(request_key, alternate_key, shop_status, order_status, sku, quantity, audit)
    LOOP
        SELECT c.resource INTO STRICT trial_order_id
        FROM critical.commands c
        WHERE c.tenant = 'demo' AND c.subject = 'alice' AND c.operation = 'checkout'
          AND c.request_key IN (expected.request_key, expected.alternate_key);

        SELECT array_agg(n.trigger_type || ':' || (n.data->>'actor') ORDER BY (n.data->>'seq')::bigint),
               max(n.created_at) FILTER (WHERE n.trigger_type = 'order.placed'),
               max(n.created_at) FILTER (WHERE n.trigger_type = 'order.shipped'),
               max(n.created_at) FILTER (WHERE n.trigger_type = 'order.delivered'),
               max(n.created_at) FILTER (WHERE n.trigger_type = 'order.cancelled')
        INTO event_audit, trial_placed_at, trial_shipped_at, trial_delivered_at, trial_canceled_at
        FROM public.notification n
        WHERE n.channel = 'shop.outbox' AND n.resource_type = 'order'
          AND n."to" = 'demo' AND n.resource_id = trial_order_id AND n.deleted_at IS NULL;

        IF event_audit IS DISTINCT FROM expected.audit THEN
            RAISE EXCEPTION 'Unexpected lifecycle events or actors for order %', trial_order_id;
        END IF;

        IF NOT EXISTS (
            SELECT FROM public."order" o
            WHERE o.id = trial_order_id AND o.deleted_at IS NULL
              AND o.status::text = expected.order_status AND o.metadata->>'status' = expected.shop_status
              AND o.created_at = trial_placed_at AND o.canceled_at IS NOT DISTINCT FROM trial_canceled_at
              AND o.updated_at = coalesce(trial_delivered_at, trial_canceled_at, trial_placed_at)
        ) OR NOT (trial_placed_at <= coalesce(trial_canceled_at, trial_placed_at)) THEN
            RAISE EXCEPTION 'Unexpected status or lifecycle timestamps for order %', trial_order_id;
        END IF;

        dispatched_quantity := CASE WHEN expected.shop_status = 'delivered' THEN expected.quantity ELSE 0 END;
        IF NOT EXISTS (
            SELECT FROM public.order_item item
            JOIN public.order_line_item line ON line.id = item.item_id
            WHERE item.order_id = trial_order_id AND item.deleted_at IS NULL AND line.deleted_at IS NULL
              AND line.product_id = expected.sku
              AND item.quantity = expected.quantity AND item.raw_quantity = shop.raw(expected.quantity)
              AND (item.fulfilled_quantity, item.shipped_quantity, item.delivered_quantity) =
                  (dispatched_quantity, dispatched_quantity, dispatched_quantity)
              AND (item.raw_fulfilled_quantity, item.raw_shipped_quantity, item.raw_delivered_quantity) =
                  (shop.raw(dispatched_quantity), shop.raw(dispatched_quantity), shop.raw(dispatched_quantity))
        ) THEN
            RAISE EXCEPTION 'Unexpected fulfillment quantities for order %', trial_order_id;
        END IF;

        IF expected.shop_status = 'delivered' THEN
            shipment_id := 'ful_' || trial_order_id;
            IF NOT EXISTS (
                SELECT FROM public.order_fulfillment link
                JOIN public.fulfillment f ON f.id = link.fulfillment_id
                JOIN public.fulfillment_item fi ON fi.fulfillment_id = f.id
                JOIN public.order_item item ON item.item_id = fi.line_item_id AND item.order_id = link.order_id
                JOIN public.inventory_item stock ON stock.id = fi.inventory_item_id
                WHERE link.order_id = trial_order_id AND f.id = shipment_id
                  AND link.deleted_at IS NULL AND f.deleted_at IS NULL AND f.canceled_at IS NULL
                  AND fi.deleted_at IS NULL AND item.deleted_at IS NULL AND stock.deleted_at IS NULL
                  AND f.location_id = 'loc_demo' AND f.provider_id = 'manual_manual'
                  AND f.shipped_at = trial_shipped_at AND f.delivered_at = trial_delivered_at
                  AND trial_placed_at <= f.shipped_at AND f.shipped_at <= f.delivered_at
                  AND fi.sku = expected.sku AND stock.sku = expected.sku
                  AND fi.quantity = expected.quantity AND fi.raw_quantity = item.raw_quantity
            ) THEN
                RAISE EXCEPTION 'Unexpected fulfillment, item or dispatch timestamps for order %', trial_order_id;
            END IF;
        END IF;
    END LOOP;

    RAISE NOTICE 'Verified native dispatch quantities, timestamps, lifecycle audit and fault attempts';
END $$;

COMMIT;
