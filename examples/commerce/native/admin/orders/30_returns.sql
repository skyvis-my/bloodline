GRANT SELECT ON public.stock_location TO shop;
GRANT SELECT, INSERT ON public.order_change TO shop;
GRANT UPDATE (status, requested_at, requested_by, confirmed_at, confirmed_by,
    canceled_at, canceled_by, no_notification, updated_at) ON public.order_change TO shop;
GRANT UPDATE (status, location_id, no_notification, requested_at, received_at, canceled_at, deleted_at)
    ON public.return TO shop;
GRANT UPDATE (applied) ON public.order_change_action TO shop;
GRANT SELECT ON public.return_item TO shop;
GRANT UPDATE (received_quantity, raw_received_quantity, metadata, updated_at) ON public.return_item TO shop;
GRANT UPDATE (return_received_quantity, raw_return_received_quantity,
    return_dismissed_quantity, raw_return_dismissed_quantity) ON public.order_item TO shop;

CREATE FUNCTION shop.admin_return_status(entry public.return) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN entry.status = 'open' THEN 'draft'
        WHEN entry.status = 'canceled' AND entry.metadata->>'withdrawn' = 'true' THEN 'withdrawn'
        WHEN entry.status = 'canceled' THEN 'cancelled'
        WHEN entry.status = 'requested' AND entry.metadata ? 'receipt' THEN 'receiving'
        WHEN entry.status = 'requested' AND entry.metadata->>'approved_at' IS NOT NULL
            AND entry.metadata->>'admin_version' IS NULL THEN 'approved'
        ELSE entry.status::text
    END;
$$;

CREATE FUNCTION shop.admin_return_lock(t text, rid text) RETURNS public.return
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    entry public.return;
BEGIN
    -- Storefront return requests and fulfillment use the same parent lock.
    SELECT o.* INTO placed FROM public."order" o
    JOIN public.return r ON r.order_id = o.id
    WHERE r.id = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
      AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT r.* INTO entry FROM public.return r
    WHERE r.id = rid AND r.order_id = placed.id AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    FOR UPDATE OF r;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF placed.version <> entry.order_version OR placed.canceled_at IS NOT NULL THEN
        PERFORM shop.reject(409);
    END IF;
    RETURN entry;
END;
$$;

CREATE FUNCTION shop.admin_return_expect(entry public.return) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    expected integer := shop.orders_expected();
BEGIN
    IF expected IS NULL THEN PERFORM shop.reject(400); END IF;
    IF expected <> coalesce((entry.metadata->>'admin_version')::integer, 1) THEN
        PERFORM shop.reject(412);
    END IF;
END;
$$;

CREATE FUNCTION shop.admin_return_touch(rid text) RETURNS void
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    UPDATE public.return r
    SET metadata = r.metadata || jsonb_build_object('admin_version', (r.metadata->>'admin_version')::integer + 1),
        updated_at = now()
    WHERE r.id = rid AND r.metadata ? 'admin_version' AND r.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.admin_return_actions(rid text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(a.details || jsonb_build_object('id', a.id, 'type', a.action)
        ORDER BY a.ordering, a.id), '[]'::jsonb)
    FROM public.order_change_action a WHERE a.return_id = rid AND a.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.admin_return_document(entry public.return) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', entry.id, 'order_id', entry.order_id, 'status', shop.admin_return_status(entry),
        'reason', entry.metadata->>'reason', 'version', coalesce((entry.metadata->>'admin_version')::integer, 1),
        'created_at', entry.created_at, 'approved_at', entry.metadata->'approved_at',
        'requested_at', entry.requested_at, 'created_by', entry.created_by,
        'received_at', entry.received_at, 'location_id', entry.location_id,
        'metadata', entry.metadata->'details'->'metadata',
        'details', coalesce(entry.metadata->'details', '{}'::jsonb)
            || CASE WHEN entry.metadata ? 'receipt' THEN jsonb_build_object('receipt', entry.metadata->'receipt')
                    ELSE '{}'::jsonb END,
        'actions', shop.admin_return_actions(entry.id)
    );
$$;

CREATE FUNCTION shop.admin_return_get(t text, rid text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('return', doc.entry, 'order_preview',
        jsonb_build_object('id', o.id, 'actions', doc.entry->'actions',
            'items', shop.order_document(o, true)->'items',
            'shipping_methods', (
                SELECT coalesce(jsonb_agg(jsonb_build_object(
                    'id', a.id, 'name', opt.name, 'shipping_option_id', a.details->'shipping_option_id',
                    'amount', a.details->'amount', 'subtotal', a.details->'amount', 'total', a.details->'amount'
                ) ORDER BY a.ordering, a.id), '[]'::jsonb)
                FROM public.order_change_action a
                LEFT JOIN public.shipping_option opt ON opt.id = a.reference_id AND opt.metadata->>'tenant' = t
                WHERE a.return_id = r.id AND a.order_id = o.id AND a.action = 'shipping-method'
                  AND a.deleted_at IS NULL
            )))
    INTO result FROM public.return r
    JOIN public."order" o ON o.id = r.order_id AND o.metadata->>'tenant' = t
        AND o.deleted_at IS NULL AND NOT o.is_draft_order
    CROSS JOIN LATERAL (SELECT shop.admin_return_document(r) AS entry) doc
    WHERE r.id = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_returns_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_get(t, rid);
$$;

CREATE FUNCTION shop.api_get_returns(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('returns', coalesce(jsonb_agg(
        shop.admin_return_document(page.entry) ORDER BY page.created_at DESC, page.id DESC), '[]'::jsonb))
    FROM (
        SELECT r AS entry, r.created_at, r.id FROM public.return r
        JOIN public."order" o ON o.id = r.order_id AND o.metadata->>'tenant' = t
            AND o.deleted_at IS NULL AND NOT o.is_draft_order
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
        ORDER BY r.created_at DESC, r.id DESC LIMIT 100
    ) page;
$$;

CREATE FUNCTION shop.admin_return_options(t text, phase text, body jsonb) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    allowed text[] := CASE phase
        WHEN 'begin' THEN ARRAY['order_id','location_id','description','internal_note','no_notification','metadata']
        WHEN 'update' THEN ARRAY['location_id','no_notification','metadata']
        WHEN 'request' THEN ARRAY['no_notification']
        WHEN 'receive' THEN ARRAY['description','internal_note','metadata']
        WHEN 'confirm' THEN ARRAY['no_notification']
        ELSE ARRAY[]::text[]
    END;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - allowed <> '{}'::jsonb
        OR (phase = 'begin' AND coalesce(btrim(body->>'order_id'), '') = '')
        OR (phase = 'update' AND body = '{}'::jsonb)
        OR EXISTS (SELECT FROM jsonb_each(body) WHERE CASE
            WHEN key = 'metadata' THEN jsonb_typeof(value) NOT IN ('object', 'null')
            WHEN key = 'no_notification' THEN jsonb_typeof(value) <> 'boolean'
            ELSE jsonb_typeof(value) <> 'string' OR octet_length(value #>> '{}') > 1024
        END) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'location_id' AND NOT EXISTS (
        SELECT FROM public.stock_location loc WHERE loc.id = body->>'location_id'
          AND loc.deleted_at IS NULL AND (loc.metadata->>'tenant' = t
            OR (loc.metadata->>'tenant' IS NULL AND loc.id = 'loc_' || t))
    ) THEN PERFORM shop.reject(404); END IF;
END;
$$;

CREATE FUNCTION shop.return_begin(t text, who text, body jsonb, storefront boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    return_id text := shop.uid('return_');
BEGIN
    PERFORM shop.admin_return_options(t, 'begin', body);
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = body->>'order_id' AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND (NOT storefront OR o.metadata->>'subject'=who)
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF (NOT storefront AND coalesce(placed.metadata->>'fulfillment_status', placed.metadata->>'status') IS DISTINCT FROM 'delivered')
        OR placed.canceled_at IS NOT NULL
        OR EXISTS (
            SELECT FROM public.return r WHERE r.order_id = placed.id AND r.deleted_at IS NULL
              AND r.status NOT IN ('canceled', 'received')
        ) OR NOT EXISTS (
            SELECT FROM public.order_item i
            WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
              AND least(i.quantity, CASE WHEN storefront THEN i.fulfilled_quantity ELSE i.delivered_quantity END) > i.return_requested_quantity
                + i.return_received_quantity + i.return_dismissed_quantity + i.written_off_quantity
        ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.return (id, order_id, order_version, status, created_by, location_id, no_notification, metadata)
    VALUES (return_id, placed.id, placed.version, 'open', who, body->>'location_id',
        (body->>'no_notification')::boolean, jsonb_build_object(
            'tenant', t, 'reason', CASE WHEN storefront THEN 'store' ELSE 'admin' END, 'store_request', storefront, 'admin_version', 1, 'details', body - 'order_id'));
    INSERT INTO public.order_change (
        id, order_id, version, return_id, change_type, created_by, description, internal_note, no_notification, metadata
    ) VALUES (
        shop.uid('ordch_'), placed.id, placed.version, return_id, 'return', who,
        body->>'description', body->>'internal_note', (body->>'no_notification')::boolean,
        jsonb_build_object('tenant', t)
    );
    RETURN shop.admin_return_get(t, return_id);
END;
$$;

CREATE FUNCTION shop.api_return_begin(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.return_begin(t,who,body,false)
$$;

CREATE FUNCTION shop.admin_return_request_items(entry public.return) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item record;
BEGIN
    FOR item IN
        SELECT a.reference_id AS item_id, sum((a.details->>'quantity')::numeric) AS quantity
        FROM public.order_change_action a
        WHERE a.return_id = entry.id AND a.action = 'request-items' AND a.deleted_at IS NULL
        GROUP BY a.reference_id ORDER BY a.reference_id
    LOOP
        UPDATE public.order_item i
        SET return_requested_quantity = i.return_requested_quantity + item.quantity,
            raw_return_requested_quantity = shop.raw(i.return_requested_quantity + item.quantity),
            updated_at = now()
        WHERE i.order_id = entry.order_id AND i.version = entry.order_version AND i.item_id = item.item_id
          AND i.deleted_at IS NULL AND item.quantity > 0
          AND item.quantity + i.return_requested_quantity + i.return_received_quantity
              + i.return_dismissed_quantity + i.written_off_quantity <= least(i.quantity,
                  CASE WHEN entry.metadata->>'store_request'='true' THEN i.fulfilled_quantity ELSE i.delivered_quantity END);
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    END LOOP;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.return_item (id, return_id, item_id, quantity, raw_quantity, reason_id, note, metadata)
    SELECT a.id, entry.id, a.reference_id, (a.details->>'quantity')::numeric,
        shop.raw((a.details->>'quantity')::numeric), a.details->>'reason_id',
        coalesce(a.details->>'internal_note', a.details->>'description'), a.details->'metadata'
    FROM public.order_change_action a
    WHERE a.return_id = entry.id AND a.action = 'request-items' AND a.deleted_at IS NULL;
END;
$$;

CREATE FUNCTION shop.admin_return_release(entry public.return) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item record;
BEGIN
    FOR item IN
        SELECT ri.item_id, sum(ri.quantity) AS quantity FROM public.return_item ri
        WHERE ri.return_id = entry.id AND ri.deleted_at IS NULL
        GROUP BY ri.item_id ORDER BY ri.item_id
    LOOP
        UPDATE public.order_item i
        SET return_requested_quantity = i.return_requested_quantity - item.quantity,
            raw_return_requested_quantity = shop.raw(i.return_requested_quantity - item.quantity),
            updated_at = now()
        WHERE i.order_id = entry.order_id AND i.version = entry.order_version AND i.item_id = item.item_id
          AND i.deleted_at IS NULL AND i.return_requested_quantity >= item.quantity;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    END LOOP;
END;
$$;

CREATE FUNCTION shop.admin_return_receipt(t text, entry public.return) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    item record;
    demand record;
    stock public.inventory_level;
BEGIN
    FOR item IN
        WITH quantities AS (
            SELECT a.reference_id AS item_id,
                sum(CASE WHEN a.action = 'receive-items' THEN (a.details->>'quantity')::numeric ELSE 0 END) AS received,
                sum(CASE WHEN a.action = 'dismiss-items' THEN (a.details->>'quantity')::numeric ELSE 0 END) AS dismissed
            FROM public.order_change_action a
            WHERE a.return_id = entry.id AND a.deleted_at IS NULL AND a.action IN ('receive-items', 'dismiss-items')
            GROUP BY a.reference_id
        ), requested AS (
            SELECT ri.item_id, sum(ri.quantity) AS quantity FROM public.return_item ri
            WHERE ri.return_id = entry.id AND ri.deleted_at IS NULL
            GROUP BY ri.item_id
        )
        SELECT coalesce(r.item_id, q.item_id) AS item_id, coalesce(q.received, 0) AS received,
            coalesce(q.dismissed, 0) AS dismissed, r.quantity
        FROM requested r FULL JOIN quantities q ON q.item_id = r.item_id ORDER BY 1
    LOOP
        IF item.quantity IS DISTINCT FROM item.received + item.dismissed THEN
            PERFORM shop.reject(409);
        END IF;
        UPDATE public.order_item i
        SET return_requested_quantity = i.return_requested_quantity - item.quantity,
            raw_return_requested_quantity = shop.raw(i.return_requested_quantity - item.quantity),
            return_received_quantity = i.return_received_quantity + item.received,
            raw_return_received_quantity = shop.raw(i.return_received_quantity + item.received),
            return_dismissed_quantity = i.return_dismissed_quantity + item.dismissed,
            raw_return_dismissed_quantity = shop.raw(i.return_dismissed_quantity + item.dismissed),
            updated_at = now()
        WHERE i.order_id = entry.order_id AND i.version = entry.order_version AND i.item_id = item.item_id
          AND i.deleted_at IS NULL AND i.return_requested_quantity >= item.quantity;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

        WITH matches AS (
            SELECT ri.id, least(ri.quantity, greatest(0, item.received + ri.quantity
                - sum(ri.quantity) OVER (ORDER BY a.ordering, ri.id))) AS received
            FROM public.return_item ri
            JOIN public.order_change_action a ON a.id = ri.id AND a.return_id = entry.id
            WHERE ri.return_id = entry.id AND ri.item_id = item.item_id AND ri.deleted_at IS NULL
        )
        UPDATE public.return_item ri
        SET received_quantity = m.received, raw_received_quantity = shop.raw(m.received),
            metadata = coalesce(ri.metadata, '{}'::jsonb)
                || jsonb_build_object('dismissed_quantity', ri.quantity - m.received),
            updated_at = now()
        FROM matches m WHERE m.id = ri.id;
    END LOOP;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    SELECT o.* INTO STRICT placed FROM public."order" o WHERE o.id = entry.order_id
      AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL;

    FOR demand IN
        WITH receipts AS (
            SELECT a.reference_id AS line_id, sum((a.details->>'quantity')::numeric) AS received
            FROM public.order_change_action a
            WHERE a.return_id = entry.id AND a.deleted_at IS NULL AND a.action = 'receive-items'
            GROUP BY a.reference_id
        ), allocations AS (
            SELECT used.*, i.quantity AS ordered, i.return_received_quantity AS received,
                i.return_received_quantity - r.received AS previous_received,
                sum(used.required) OVER component AS component_required,
                row_number() OVER (component ORDER BY used.required DESC, used.level_id COLLATE "C") AS priority
            FROM receipts r
            JOIN public.order_item i ON i.item_id = r.line_id AND i.order_id = entry.order_id
                AND i.version = entry.order_version AND i.deleted_at IS NULL
            JOIN shop.order_stock(placed) used ON used.line_id = i.item_id
            WINDOW component AS (PARTITION BY used.line_id, used.item_id)
        ), credits AS (
            -- Each credit is the change in the cumulative share. At full receipt
            -- use the original quantity directly so division cannot change it.
            SELECT a.*, (CASE WHEN received = ordered THEN required ELSE received * required / ordered END)
                - previous_received * required / ordered AS level_credit,
                (CASE WHEN received = ordered THEN component_required
                    ELSE received * component_required / ordered END)
                - previous_received * component_required / ordered AS component_credit
            FROM allocations a
        ), balanced AS (
            -- Assign the rounding remainder to the largest source allocation.
            -- Resolve the destination afterward so switching locations cannot
            -- change how much of the component has already been credited.
            SELECT c.*, CASE WHEN priority = 1 THEN component_credit - coalesce(
                sum(level_credit) FILTER (WHERE priority <> 1) OVER (PARTITION BY line_id, item_id), 0)
                ELSE level_credit END AS quantity
            FROM credits c
        )
        SELECT level.id AS level_id, credit.item_id, sum(credit.quantity) AS quantity
        FROM balanced credit
        -- Allocations without a purchase level were backordered.
        LEFT JOIN public.inventory_level level ON level.inventory_item_id = credit.item_id AND level.deleted_at IS NULL
            AND CASE
                WHEN entry.location_id IS NOT NULL THEN level.location_id = entry.location_id
                WHEN credit.level_id IS NOT NULL THEN level.id = credit.level_id
                ELSE level.location_id = 'loc_' || t
            END
        GROUP BY level.id, credit.item_id
        ORDER BY level.id COLLATE "C"
    LOOP
        SELECT level.* INTO stock FROM public.inventory_level level
        JOIN public.stock_location l ON l.id = level.location_id AND shop.catalog_location_owned(l, t)
        WHERE level.id = demand.level_id AND level.inventory_item_id = demand.item_id
          AND level.deleted_at IS NULL
        FOR UPDATE OF level;
        IF NOT FOUND OR stock.stocked_quantity > 9223372036854775807 - demand.quantity THEN
            PERFORM shop.reject(409);
        END IF;
        UPDATE public.inventory_level
        SET stocked_quantity = stock.stocked_quantity + demand.quantity,
            raw_stocked_quantity = shop.raw(stock.stocked_quantity + demand.quantity), updated_at = now()
        WHERE id = stock.id;
    END LOOP;
END;
$$;

CREATE FUNCTION shop.admin_return_transition(t text, who text, rid text, phase text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    entry public.return;
    current_status text;
    required_status text := CASE phase
        WHEN 'update' THEN 'draft'
        WHEN 'request' THEN 'draft'
        WHEN 'withdraw' THEN 'draft'
        WHEN 'receive' THEN 'requested'
        WHEN 'undo' THEN 'receiving'
        WHEN 'confirm' THEN 'receiving'
    END;
BEGIN
    PERFORM shop.admin_return_options(t, phase, body);
    entry := shop.admin_return_lock(t, rid);
    PERFORM shop.admin_return_expect(entry);
    current_status := shop.admin_return_status(entry);
    IF entry.metadata->>'admin_version' IS NULL OR current_status IS DISTINCT FROM required_status THEN
        PERFORM shop.reject(409);
    END IF;

    CASE phase
        WHEN 'request' THEN PERFORM shop.admin_return_request_items(entry);
        WHEN 'undo' THEN
            UPDATE public.order_change_action a SET deleted_at = now(), updated_at = now()
            WHERE a.return_id = rid AND a.deleted_at IS NULL AND a.action IN ('receive-items', 'dismiss-items');
        WHEN 'confirm' THEN PERFORM shop.admin_return_receipt(t, entry);
        ELSE NULL;
    END CASE;

    IF phase IN ('request', 'withdraw', 'confirm') THEN
        UPDATE public.order_change c
        SET status = CASE phase WHEN 'request' THEN 'requested' WHEN 'confirm' THEN 'confirmed' ELSE 'canceled' END,
            requested_at = CASE WHEN phase = 'request' THEN now() ELSE c.requested_at END,
            requested_by = CASE WHEN phase = 'request' THEN who ELSE c.requested_by END,
            confirmed_at = CASE WHEN phase = 'confirm' THEN now() END,
            confirmed_by = CASE WHEN phase = 'confirm' THEN who END,
            canceled_at = CASE WHEN phase = 'withdraw' THEN now() END,
            canceled_by = CASE WHEN phase = 'withdraw' THEN who END,
            no_notification = coalesce((body->>'no_notification')::boolean, c.no_notification),
            updated_at = now()
        WHERE c.return_id = rid AND c.order_id = entry.order_id AND c.change_type = 'return'
          AND c.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    ELSIF phase = 'update' AND body ? 'no_notification' THEN
        UPDATE public.order_change c
        SET no_notification = (body->>'no_notification')::boolean, updated_at = now()
        WHERE c.return_id = rid AND c.order_id = entry.order_id AND c.change_type = 'return'
          AND c.deleted_at IS NULL;
    END IF;

    UPDATE public.return r
    SET status = CASE phase WHEN 'request' THEN 'requested'::public.return_status_enum
                  WHEN 'withdraw' THEN 'canceled'::public.return_status_enum
                  WHEN 'confirm' THEN 'received'::public.return_status_enum ELSE r.status END,
        location_id = coalesce(body->>'location_id', r.location_id),
        no_notification = coalesce((body->>'no_notification')::boolean, r.no_notification),
        requested_at = CASE WHEN phase = 'request' THEN now() ELSE r.requested_at END,
        received_at = CASE WHEN phase = 'confirm' THEN now() ELSE r.received_at END,
        canceled_at = CASE WHEN phase = 'withdraw' THEN now() ELSE r.canceled_at END,
        metadata = (CASE phase WHEN 'undo' THEN r.metadata - 'receipt'
                    WHEN 'receive' THEN r.metadata || jsonb_build_object('receipt', body)
                    WHEN 'withdraw' THEN r.metadata || '{"withdrawn":true}'::jsonb
                    ELSE r.metadata END)
            || jsonb_build_object('details', r.metadata->'details'
                || CASE WHEN phase = 'receive' THEN '{}'::jsonb ELSE body END),
        updated_at = now()
    WHERE r.id = rid;
    PERFORM shop.admin_return_touch(rid);
    IF phase IN ('request', 'confirm') THEN
        UPDATE public.order_change_action a SET applied = true, updated_at = now()
        WHERE a.return_id = rid AND a.deleted_at IS NULL AND NOT a.applied;
        PERFORM shop.event(t, who, entry.order_id,
            CASE phase WHEN 'request' THEN 'return.requested' ELSE 'return.received' END);
    END IF;
    RETURN shop.admin_return_get(t, rid);
END;
$$;

CREATE FUNCTION shop.api_post_returns_one_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    entry public.return := shop.admin_return_lock(t, rid);
BEGIN
    IF shop.admin_return_status(entry) <> 'requested' THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.admin_return_release(entry);
    UPDATE public.order_change c SET status = 'canceled', canceled_by = who, canceled_at = now(), updated_at = now()
    WHERE c.return_id = rid AND c.order_id = entry.order_id AND c.change_type = 'return' AND c.deleted_at IS NULL;
    UPDATE public.return r SET status = 'canceled', canceled_at = now(), deleted_at = now(), updated_at = now()
    WHERE r.id = rid;
    PERFORM shop.event(t, who, entry.order_id, 'return.cancelled');
    RETURN jsonb_build_object('return', jsonb_build_object('id', rid, 'order_id', entry.order_id, 'deleted', true));
END;
$$;

CREATE FUNCTION shop.api_return_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_transition(t, who, rid, 'update', body);
$$;

CREATE FUNCTION shop.api_return_request(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_transition(t, who, rid, 'request', body);
$$;

CREATE FUNCTION shop.api_return_withdraw(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_transition(t, who, rid, 'withdraw', body);
$$;

CREATE FUNCTION shop.api_return_receive(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_transition(t, who, rid, 'receive', body);
$$;

CREATE FUNCTION shop.api_return_undo(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_transition(t, who, rid, 'undo', body);
$$;

CREATE FUNCTION shop.api_return_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_transition(t, who, rid, 'confirm', body);
$$;
