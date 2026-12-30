GRANT INSERT ON public.order_credit_line TO shop;
GRANT UPDATE (canceled_at, updated_at) ON public.payment TO shop;

CREATE FUNCTION shop.cancel_payments(placed public."order", who text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collection public.payment_collection;
    payment record;
    refund_id text;
    refund_amount numeric;
    new_refunds numeric;
BEGIN
    -- Capture and refund take the order lock first. Take the same collection lock
    -- here before comparing captured and refunded amounts.
    FOR collection IN
        SELECT c.* FROM public.order_payment_collection link
        JOIN public.payment_collection c ON c.id = link.payment_collection_id
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
          AND c.deleted_at IS NULL AND c.metadata->>'tenant' = placed.metadata->>'tenant'
          AND c.metadata->>'cart_id' = placed.id
          AND c.metadata->>'subject' = coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject')
          AND c.currency_code = placed.currency_code
        ORDER BY c.id FOR UPDATE OF c
    LOOP
        new_refunds := 0;
        FOR payment IN
            SELECT p.id, p.provider_id, p.payment_session_id, captured.amount AS captured,
                   refunded.amount AS refunded, refunded.pending
            FROM public.payment p
            CROSS JOIN LATERAL (
                SELECT coalesce(sum(c.amount), 0) AS amount
                FROM public.capture c WHERE c.payment_id = p.id AND c.deleted_at IS NULL
            ) captured
            CROSS JOIN LATERAL (
                SELECT coalesce(sum(r.amount), 0) AS amount,
                       coalesce(bool_or(r.status = 'pending'), false) AS pending
                FROM public.refund r WHERE r.payment_id = p.id AND r.deleted_at IS NULL
                  AND r.status IN ('pending', 'succeeded')
            ) refunded
            WHERE p.payment_collection_id = collection.id AND p.deleted_at IS NULL
              AND p.currency_code = collection.currency_code AND p.canceled_at IS NULL
            ORDER BY p.id FOR UPDATE OF p
        LOOP
            -- A worker may close a fully refunded external session. Never
            -- synthesize a local refund for an external charge.
            IF (payment.provider_id <> 'pp_system_default' AND NOT (
                   payment.provider_id = 'pp_external' AND payment.captured > 0
                   AND payment.refunded = payment.captured AND EXISTS (
                       SELECT FROM public.payment_session s WHERE s.id = payment.payment_session_id
                         AND s.payment_collection_id = collection.id AND s.deleted_at IS NULL
                         AND s.provider_id = 'pp_external' AND s.status = 'canceled'
                   ))) OR payment.pending
               OR payment.refunded > payment.captured THEN
                PERFORM shop.reject(409);
            END IF;
            refund_amount := payment.captured - payment.refunded;
            IF payment.captured = 0 THEN
                UPDATE public.payment SET canceled_at = now(), updated_at = now() WHERE id = payment.id;
            ELSIF refund_amount > 0 THEN
                refund_id := shop.uid('refund_');
                INSERT INTO public.refund (id, payment_id, amount, raw_amount, status, note, created_by)
                VALUES (refund_id, payment.id, refund_amount, shop.raw(refund_amount), 'succeeded', 'Order canceled', who);
                PERFORM shop.settle(placed.id, 'refund', refund_id, refund_amount);
                new_refunds := new_refunds + refund_amount;
            END IF;

            -- Native refunds recorded before cancellation may lack a credit line.
            -- Reconcile each succeeded refund once, including the refund above.
            INSERT INTO public.order_credit_line (id, order_id, amount, raw_amount, reference, reference_id, version)
            SELECT shop.uid('ordercl_'), placed.id, r.amount, r.raw_amount, 'refund', r.id, placed.version
            FROM public.refund r
            WHERE r.payment_id = payment.id AND r.deleted_at IS NULL AND r.status = 'succeeded'
              AND NOT EXISTS (
                  SELECT FROM public.order_credit_line c WHERE c.order_id = placed.id AND c.deleted_at IS NULL
                    AND c.reference = 'refund' AND c.reference_id = r.id
              );
        END LOOP;

        UPDATE public.payment_session s SET status = 'canceled', updated_at = now()
        WHERE s.payment_collection_id = collection.id AND s.deleted_at IS NULL
          AND s.status NOT IN ('canceled', 'captured', 'error')
          AND NOT EXISTS (
              SELECT FROM public.payment p
              JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
              WHERE p.payment_session_id = s.id AND p.payment_collection_id = collection.id
                AND p.deleted_at IS NULL
          );
        UPDATE public.payment_collection c SET status = 'canceled', updated_at = now(),
            refunded_amount = coalesce(c.refunded_amount, 0) + new_refunds,
            raw_refunded_amount = shop.raw(coalesce(c.refunded_amount, 0) + new_refunds)
        WHERE c.id = collection.id;
    END LOOP;

    PERFORM shop.refresh_order_summary(placed.id);
END;
$$;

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

    IF previous_status = 'placed' AND placed.metadata @> '{"stock_reserved":true}' THEN
        IF next_status = 'cancelled' THEN PERFORM shop.settle_holds(placed); END IF;
    ELSIF previous_status = 'placed' THEN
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

    IF next_status = 'cancelled' THEN
        PERFORM shop.cancel_payments(placed, who);
        PERFORM shop.place_order_record(t, rid, 'cancellation', 'confirmed', rid);
    ELSE
        PERFORM shop.ship(rid, next_status);
        PERFORM shop.place_order_record(t, rid, 'fulfillment',
            CASE next_status WHEN 'shipped' THEN 'created' ELSE 'confirmed' END, 'ful_' || rid);
    END IF;
    PERFORM shop.event(t, who, rid, 'order.' || next_status);
    RETURN shop.order_get(t, who, rid, '{"admin":true}');
END;
$$;
