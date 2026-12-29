CREATE FUNCTION shop.exchange_action(
    t text, rid text, target text, input jsonb, lane text, verb text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change := shop.exchange_lock(t, rid);
    placed public."order";
    saved public.order_change_action;
    action_type text;
    allowed text[] := ARRAY['internal_note', 'metadata'];
    shipping boolean := lane IN ('inbound/shipping-method', 'outbound/shipping-method');
    outbound boolean := lane = 'outbound/items';
    batch jsonb;
    candidate jsonb;
    action_id text;
    source_id text;
    default_amount numeric;
    action_amount numeric;
    bought numeric;
    used numeric;
    units integer;
BEGIN
    PERFORM shop.exchange_expected(change);
    IF change.status <> 'pending' THEN PERFORM shop.reject(409); END IF;

    action_type := CASE lane
        WHEN 'inbound/items' THEN 'RETURN_ITEM'
        WHEN 'outbound/items' THEN 'ITEM_ADD'
        WHEN 'inbound/shipping-method' THEN 'SHIPPING_ADD'
        WHEN 'outbound/shipping-method' THEN 'SHIPPING_ADD'
    END;
    IF action_type IS NULL OR verb NOT IN ('add', 'edit', 'remove')
        OR jsonb_typeof(input) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    IF verb <> 'add' THEN
        SELECT a.* INTO saved FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.order_id = change.order_id
            AND a.exchange_id = rid AND a.id = target AND a.reference = lane
            AND NOT a.applied AND a.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF verb = 'remove' THEN
            UPDATE public.order_change_action
            SET deleted_at = now(), updated_at = now()
            WHERE id = saved.id;
            PERFORM shop.exchange_bump(change);
            RETURN shop.exchange_document(t, rid);
        END IF;
    END IF;
    IF input = '{}' THEN PERFORM shop.reject(400); END IF;

    IF shipping THEN
        allowed := allowed || ARRAY['custom_amount', 'description'];
        IF verb = 'add' THEN allowed := array_append(allowed, 'shipping_option_id'); END IF;
    ELSIF outbound THEN
        allowed := allowed || ARRAY['quantity', 'unit_price', 'allow_backorder'];
        IF verb = 'add' THEN allowed := array_append(allowed, 'variant_id'); END IF;
    ELSE
        allowed := allowed || ARRAY['quantity', 'reason_id', 'description'];
        IF verb = 'add' THEN allowed := array_append(allowed, 'id'); END IF;
    END IF;

    IF verb = 'add' AND NOT shipping THEN
        IF input - ARRAY['items', 'location_id'] <> '{}' OR
            jsonb_typeof(input->'items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF input ? 'location_id' THEN
            IF outbound OR jsonb_typeof(input->'location_id') IS DISTINCT FROM 'string' THEN
                PERFORM shop.reject(400);
            END IF;
            IF NOT EXISTS (
                SELECT FROM public.stock_location loc
                WHERE loc.id IN (input->>'location_id', shop.pid(t, input->>'location_id'))
                    AND loc.deleted_at IS NULL
                    AND (loc.metadata->>'tenant' = t
                         OR (loc.metadata->>'tenant' IS NULL AND loc.id = 'loc_' || t))
            ) THEN PERFORM shop.reject(404); END IF;
        END IF;
        batch := input->'items';
    ELSE
        batch := jsonb_build_array(input);
    END IF;
    IF jsonb_array_length(batch) = 0 THEN PERFORM shop.reject(400); END IF;
    IF verb = 'add' AND jsonb_array_length(batch) + (
        SELECT count(*) FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.exchange_id = rid AND a.deleted_at IS NULL
    ) > 100 THEN PERFORM shop.reject(409); END IF;

    SELECT o.* INTO STRICT placed FROM public."order" o
    WHERE o.id = change.order_id AND o.metadata->>'tenant' = t;

    FOR candidate IN SELECT value FROM jsonb_array_elements(batch) LOOP
        IF jsonb_typeof(candidate) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
        IF candidate - allowed <> '{}' OR EXISTS (
            SELECT FROM jsonb_each(candidate) WHERE
                CASE
                    WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
                    WHEN key = 'allow_backorder' THEN jsonb_typeof(value) <> 'boolean'
                    WHEN key IN ('custom_amount', 'unit_price', 'quantity') THEN
                        jsonb_typeof(value) <> 'number' OR value::text !~ '^[0-9]{1,9}$'
                    ELSE jsonb_typeof(value) <> 'string' OR octet_length(value #>> '{}') > 1024
                END
        ) THEN PERFORM shop.reject(400); END IF;

        IF verb = 'add' THEN
            IF lane = 'inbound/items' THEN
                IF NOT candidate ? 'id' THEN PERFORM shop.reject(400); END IF;
                candidate := (candidate - 'id') || jsonb_build_object('item_id', candidate->'id')
                    || (input - 'items');
            END IF;
            action_id := shop.uid('act_');
            candidate := candidate || jsonb_build_object('id', action_id, 'type', lane);
        ELSE
            action_id := saved.id;
            candidate := saved.details || candidate;
        END IF;

        action_amount := NULL;
        IF shipping THEN
            IF NOT candidate ? 'shipping_option_id' THEN PERFORM shop.reject(400); END IF;
            SELECT option_row.id, trim_scale(p.amount) INTO source_id, default_amount
            FROM public.shipping_option option_row
            JOIN public.shipping_option_price_set link
                ON link.shipping_option_id = option_row.id AND link.deleted_at IS NULL
            JOIN public.price_set price_set ON price_set.id = link.price_set_id AND price_set.deleted_at IS NULL
            JOIN public.price p ON p.price_set_id = price_set.id AND p.deleted_at IS NULL
                AND p.currency_code = placed.currency_code AND p.price_list_id IS NULL
                AND coalesce(p.rules_count, 0) = 0 AND p.min_quantity IS NULL AND p.max_quantity IS NULL
            WHERE option_row.id IN (candidate->>'shipping_option_id', shop.pid(t, candidate->>'shipping_option_id'))
                AND option_row.metadata->>'tenant' = t AND option_row.deleted_at IS NULL
            ORDER BY (option_row.id = shop.pid(t, candidate->>'shipping_option_id')) DESC, p.id
            LIMIT 1;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
            action_amount := coalesce((candidate->>'custom_amount')::numeric, default_amount);
            candidate := candidate || jsonb_build_object('amount', action_amount);
        ELSE
            units := (candidate->>'quantity')::integer;
            IF units IS NULL OR units NOT BETWEEN 1 AND 99 THEN PERFORM shop.reject(400); END IF;
            IF outbound THEN
                IF NOT candidate ? 'variant_id' THEN PERFORM shop.reject(400); END IF;
                SELECT v.id, trim_scale(p.amount * 100) INTO source_id, default_amount
                FROM public.product_variant v
                JOIN public.product product ON product.id = v.product_id AND product.deleted_at IS NULL
                    AND product.metadata->>'tenant' = t
                JOIN public.product_variant_price_set link ON link.variant_id = v.id AND link.deleted_at IS NULL
                JOIN public.price_set price_set ON price_set.id = link.price_set_id AND price_set.deleted_at IS NULL
                JOIN public.price p ON p.price_set_id = price_set.id AND p.deleted_at IS NULL
                    AND p.currency_code = placed.currency_code AND p.price_list_id IS NULL
                    AND coalesce(p.rules_count, 0) = 0
                    AND (p.min_quantity IS NULL OR units >= p.min_quantity)
                    AND (p.max_quantity IS NULL OR units <= p.max_quantity)
                WHERE v.deleted_at IS NULL
                    AND v.id IN (candidate->>'variant_id', shop.pid(t, candidate->>'variant_id'))
                ORDER BY (v.id = shop.pid(t, candidate->>'variant_id')) DESC, p.min_quantity DESC NULLS LAST, p.id
                LIMIT 1;
                IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
                action_amount := coalesce((candidate->>'unit_price')::numeric, default_amount);
                candidate := candidate || jsonb_build_object('unit_price', action_amount);
            ELSE
                IF candidate ? 'reason_id' AND NOT EXISTS (
                    SELECT FROM public.return_reason r
                    WHERE r.id IN (candidate->>'reason_id', shop.pid(t, candidate->>'reason_id'))
                        AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
                ) THEN PERFORM shop.reject(404); END IF;

                -- This endpoint names received products by the order preview's product handle.
                SELECT p.id, sum(i.quantity) INTO source_id, bought
                FROM public.order_item i
                JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
                JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
                WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
                    AND p.id = shop.pid(t, candidate->>'item_id')
                    AND p.metadata->>'external_id' = candidate->>'item_id'
                GROUP BY p.id;
                IF NOT FOUND OR bought <= 0 THEN PERFORM shop.reject(404); END IF;
                SELECT coalesce(sum((a.details->>'quantity')::numeric), 0) INTO used
                FROM public.order_change_action a
                WHERE a.order_change_id = change.id AND a.exchange_id = rid
                    AND a.reference = lane AND a.reference_id = source_id
                    AND a.id <> action_id AND a.deleted_at IS NULL;
                IF used + units > bought THEN PERFORM shop.reject(409); END IF;
            END IF;
        END IF;

        IF verb = 'add' THEN
            INSERT INTO public.order_change_action (
                id, order_id, version, order_change_id, reference, reference_id, action,
                details, amount, raw_amount, internal_note, return_id, exchange_id
            ) VALUES (
                action_id, change.order_id, change.version, change.id, lane, source_id, action_type,
                candidate, action_amount / 100, shop.raw(action_amount / 100), candidate->>'internal_note',
                change.return_id, rid
            );
        ELSE
            UPDATE public.order_change_action
            SET details = candidate, amount = action_amount / 100, raw_amount = shop.raw(action_amount / 100),
                internal_note = candidate->>'internal_note', updated_at = now()
            WHERE id = saved.id;
        END IF;
    END LOOP;

    PERFORM shop.exchange_bump(change);
    RETURN shop.exchange_document(t, rid);
END;
$$;

GRANT SELECT, INSERT ON public.order_change_action TO shop;
GRANT UPDATE (details, amount, raw_amount, internal_note, updated_at, deleted_at)
    ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;
GRANT SELECT ON public.stock_location, public.shipping_option, public.shipping_option_price_set TO shop;

CREATE FUNCTION shop.api_exchange_inbound_items_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'inbound/items', 'add');
$$;

CREATE FUNCTION shop.api_exchange_inbound_items_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'inbound/items', 'edit');
$$;

CREATE FUNCTION shop.api_exchange_inbound_items_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'inbound/items', 'remove');
$$;

CREATE FUNCTION shop.api_exchange_inbound_shipping_method_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'inbound/shipping-method', 'add');
$$;

CREATE FUNCTION shop.api_exchange_inbound_shipping_method_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'inbound/shipping-method', 'edit');
$$;

CREATE FUNCTION shop.api_exchange_inbound_shipping_method_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'inbound/shipping-method', 'remove');
$$;

CREATE FUNCTION shop.api_exchange_outbound_items_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'outbound/items', 'add');
$$;

CREATE FUNCTION shop.api_exchange_outbound_items_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'outbound/items', 'edit');
$$;

CREATE FUNCTION shop.api_exchange_outbound_items_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'outbound/items', 'remove');
$$;

CREATE FUNCTION shop.api_exchange_outbound_shipping_method_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'outbound/shipping-method', 'add');
$$;

CREATE FUNCTION shop.api_exchange_outbound_shipping_method_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'outbound/shipping-method', 'edit');
$$;

CREATE FUNCTION shop.api_exchange_outbound_shipping_method_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.exchange_action(t, rid, sub_id, body, 'outbound/shipping-method', 'remove');
$$;
