-- Claim edits stage changes against the owned order. Only claim items are
-- materialized as claim records; inbound and outbound actions are pending.
CREATE FUNCTION shop.claim_action_items(t text, placed public."order", product_key text)
RETURNS TABLE (item_id text, quantity numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT i.item_id, sum(i.quantity)
    FROM public.order_item i
    JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
    JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        AND p.metadata->>'external_id' = product_key
    WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
    GROUP BY i.item_id
$$;

CREATE FUNCTION shop.claim_action_materialize(
    t text, placed public."order", claim_id text, action_id text, details jsonb
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    remaining numeric := (details->>'quantity')::numeric;
    line record;
    allocated numeric;
BEGIN
    UPDATE public.order_claim_item i SET deleted_at = now(), updated_at = now()
    WHERE i.claim_id = claim_action_materialize.claim_id
      AND i.metadata->>'claim_action_id' = action_id AND i.deleted_at IS NULL;

    IF details IS NULL THEN RETURN; END IF;
    FOR line IN
        SELECT bought.item_id, bought.quantity - coalesce((
            SELECT sum(i.quantity) FROM public.order_claim_item i
            WHERE i.claim_id = claim_action_materialize.claim_id AND i.item_id = bought.item_id
              AND i.deleted_at IS NULL AND i.metadata ? 'claim_action_id'
        ), 0) AS available
        FROM shop.claim_action_items(t, placed, details->>'item_id') bought
        ORDER BY bought.item_id
    LOOP
        allocated := least(remaining, line.available);
        IF allocated <= 0 THEN CONTINUE; END IF;
        INSERT INTO public.order_claim_item (id, claim_id, item_id, reason, quantity, raw_quantity, note, metadata)
        VALUES (shop.uid('claitem_'), claim_action_materialize.claim_id, line.item_id,
                (details->>'reason')::public.claim_reason_enum, allocated, shop.raw(allocated),
                details->>'internal_note', coalesce(details->'metadata', '{}'::jsonb) ||
                jsonb_build_object('claim_action_id', action_id));
        remaining := remaining - allocated;
        EXIT WHEN remaining = 0;
    END LOOP;
    IF remaining <> 0 THEN PERFORM shop.reject(409); END IF;
END;
$$;

CREATE FUNCTION shop.claim_action_mutate(
    t text, who text, rid text, target text, body jsonb, lane text, verb text
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    expected integer := shop.orders_expected();
    entry public.order_claim;
    placed public."order";
    change public.order_change;
    previous public.order_change_action;
    shipping boolean := lane IN ('inbound/shipping-method', 'outbound/shipping-method');
    outbound boolean := lane = 'outbound/items';
    allowed text[] := ARRAY['internal_note', 'metadata'];
    batch jsonb;
    candidate jsonb;
    action_id text;
    option_key text;
    catalog_id text;
    location_key text;
    reason_key text;
    price_minor numeric;
    bought numeric;
    used numeric;
    quantity integer;
BEGIN
    IF expected IS NULL OR expected <= 0 OR jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    entry := shop.claims_lock(t, rid);
    SELECT o.* INTO STRICT placed FROM public."order" o
    WHERE o.id = entry.order_id AND o.metadata->>'tenant' = t;
    SELECT c.* INTO change FROM public.order_change c
    WHERE c.claim_id = entry.id AND c.order_id = entry.order_id
      AND c.change_type = 'claim' AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF (entry.metadata->>'version')::integer IS DISTINCT FROM expected THEN
        PERFORM shop.reject(412);
    END IF;
    IF change.status <> 'pending' OR entry.canceled_at IS NOT NULL THEN
        PERFORM shop.reject(409);
    END IF;

    IF verb <> 'add' THEN
        SELECT a.* INTO previous FROM public.order_change_action a
        WHERE a.id = target AND a.order_change_id = change.id AND a.order_id = placed.id
          AND a.claim_id = entry.id AND a.details->>'type' = lane
          AND a.deleted_at IS NULL AND NOT a.applied
        FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;

    IF verb = 'remove' THEN
        IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
        UPDATE public.order_change_action a SET deleted_at = now(), updated_at = now()
        WHERE a.id = previous.id;
        IF lane = 'claim-items' THEN
            PERFORM shop.claim_action_materialize(t, placed, entry.id, previous.id, NULL);
        END IF;
    ELSE
        IF body = '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
        IF shipping THEN
            allowed := allowed || ARRAY['custom_amount', 'description'];
            IF verb = 'add' THEN allowed := allowed || ARRAY['shipping_option_id']; END IF;
        ELSIF outbound THEN
            allowed := allowed || ARRAY['quantity', 'unit_price', 'allow_backorder'];
            IF verb = 'add' THEN allowed := allowed || ARRAY['variant_id']; END IF;
        ELSE
            allowed := allowed || ARRAY['quantity', 'reason_id', 'description'];
            IF lane = 'claim-items' THEN allowed := allowed || ARRAY['reason']; END IF;
            IF verb = 'add' THEN allowed := allowed || ARRAY['id']; END IF;
        END IF;

        IF verb = 'add' AND NOT shipping THEN
            IF body - ARRAY['items', 'location_id'] <> '{}'::jsonb
               OR jsonb_typeof(body->'items') IS DISTINCT FROM 'array' THEN
                PERFORM shop.reject(400);
            END IF;
            IF body ? 'location_id' THEN
                IF lane <> 'inbound/items' OR jsonb_typeof(body->'location_id') <> 'string' THEN
                    PERFORM shop.reject(400);
                END IF;
                location_key := body->>'location_id';
                IF NOT EXISTS (
                    SELECT FROM public.stock_location l
                    WHERE l.deleted_at IS NULL AND (
                        l.id = 'loc_' || t AND location_key = l.id
                        OR l.metadata->>'tenant' = t AND location_key IN (l.id, l.metadata->>'external_id')
                    )
                ) THEN PERFORM shop.reject(404); END IF;
            END IF;
            batch := body->'items';
        ELSE
            batch := jsonb_build_array(body);
        END IF;

        IF jsonb_array_length(batch) = 0 THEN PERFORM shop.reject(400); END IF;
        IF verb = 'add' AND jsonb_array_length(batch) + (
            SELECT count(*) FROM public.order_change_action a
            WHERE a.order_change_id = change.id AND a.claim_id = entry.id AND a.deleted_at IS NULL
        ) > 100 THEN PERFORM shop.reject(409); END IF;

        FOR candidate IN SELECT value FROM jsonb_array_elements(batch) LOOP
            IF jsonb_typeof(candidate) <> 'object' THEN PERFORM shop.reject(400); END IF;
            IF candidate - allowed <> '{}'::jsonb OR EXISTS (
                SELECT FROM jsonb_each(candidate) AS member
                WHERE CASE
                    WHEN member.key = 'metadata' THEN jsonb_typeof(member.value) <> 'object'
                    WHEN member.key = 'allow_backorder' THEN jsonb_typeof(member.value) <> 'boolean'
                    WHEN member.key IN ('custom_amount', 'unit_price', 'quantity') THEN
                        jsonb_typeof(member.value) <> 'number' OR member.value::text !~ '^[0-9]{1,9}$'
                    ELSE jsonb_typeof(member.value) <> 'string' OR octet_length(member.value #>> '{}') > 1024
                END
            ) THEN PERFORM shop.reject(400); END IF;

            IF verb = 'add' THEN
                action_id := shop.uid('act_');
                IF NOT shipping AND NOT outbound THEN
                    IF NOT candidate ? 'id' THEN PERFORM shop.reject(400); END IF;
                    candidate := (candidate - 'id') || jsonb_build_object('item_id', candidate->'id') ||
                        (body - 'items');
                END IF;
                candidate := candidate || jsonb_build_object('type', lane);
            ELSE
                action_id := previous.id;
                candidate := previous.details || candidate;
            END IF;

            catalog_id := NULL;
            price_minor := NULL;
            IF shipping THEN
                option_key := candidate->>'shipping_option_id';
                IF option_key IS NULL THEN PERFORM shop.reject(400); END IF;
                SELECT s.id, trim_scale(p.amount * 100) INTO catalog_id, price_minor
                FROM public.shipping_option s
                JOIN public.shipping_option_price_set link ON link.shipping_option_id = s.id
                    AND link.deleted_at IS NULL
                JOIN public.price p ON p.price_set_id = link.price_set_id AND p.deleted_at IS NULL
                    AND p.currency_code = placed.currency_code AND p.price_list_id IS NULL
                    AND coalesce(p.rules_count, 0) = 0
                    AND p.min_quantity IS NULL AND p.max_quantity IS NULL
                WHERE s.deleted_at IS NULL AND s.metadata->>'tenant' = t
                  AND option_key IN (s.id, s.metadata->>'external_id')
                ORDER BY (s.id = option_key) DESC, s.id, p.id LIMIT 1;
                IF NOT FOUND AND option_key = 'ground' AND placed.currency_code = 'usd' THEN
                    SELECT o->>'id', (o->>'amount')::numeric INTO catalog_id, price_minor
                    FROM jsonb_array_elements(shop.options_list(t, '', '', '{}')->'shipping_options') o
                    WHERE o->>'id' = option_key;
                END IF;
                IF catalog_id IS NULL THEN PERFORM shop.reject(404); END IF;
                price_minor := coalesce((candidate->>'custom_amount')::numeric, price_minor);
                candidate := candidate || jsonb_build_object('amount', price_minor);
            ELSE
                quantity := coalesce((candidate->>'quantity')::integer, 0);
                IF quantity NOT BETWEEN 1 AND 99 THEN PERFORM shop.reject(400); END IF;

                IF outbound THEN
                    IF NOT candidate ? 'variant_id' THEN PERFORM shop.reject(400); END IF;
                    SELECT v.id, trim_scale(p.amount * 100) INTO catalog_id, price_minor
                    FROM public.product_variant v
                    JOIN public.product product ON product.id = v.product_id
                        AND product.deleted_at IS NULL AND product.metadata->>'tenant' = t
                    JOIN public.product_variant_price_set link ON link.variant_id = v.id AND link.deleted_at IS NULL
                    JOIN public.price p ON p.price_set_id = link.price_set_id AND p.deleted_at IS NULL
                        AND p.currency_code = placed.currency_code AND p.price_list_id IS NULL
                        AND coalesce(p.rules_count, 0) = 0
                    WHERE v.deleted_at IS NULL AND candidate->>'variant_id' IN (v.id, v.metadata->>'external_id')
                    ORDER BY (v.id = candidate->>'variant_id') DESC, v.id, p.id LIMIT 1;
                    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
                    price_minor := coalesce((candidate->>'unit_price')::numeric, price_minor);
                    candidate := candidate || jsonb_build_object('unit_price', price_minor);
                ELSE
                    IF candidate ? 'reason'
                       AND candidate->>'reason' NOT IN ('missing_item', 'wrong_item', 'production_failure', 'other') THEN
                        PERFORM shop.reject(400);
                    END IF;
                    reason_key := candidate->>'reason_id';
                    IF reason_key IS NOT NULL AND NOT EXISTS (
                        SELECT FROM public.return_reason r
                        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
                          AND reason_key IN (r.id, r.metadata->>'external_id')
                    ) THEN PERFORM shop.reject(404); END IF;
                    SELECT coalesce(sum(i.quantity), 0) INTO bought
                    FROM shop.claim_action_items(t, placed, candidate->>'item_id') i;
                    IF bought <= 0 THEN PERFORM shop.reject(404); END IF;
                    SELECT coalesce(sum((a.details->>'quantity')::integer), 0) INTO used
                    FROM public.order_change_action a
                    WHERE a.order_change_id = change.id AND a.claim_id = entry.id AND a.order_id = placed.id
                      AND a.deleted_at IS NULL AND a.id <> action_id
                      AND a.details->>'type' = lane AND a.details->>'item_id' = candidate->>'item_id';
                    IF used + quantity > bought THEN PERFORM shop.reject(409); END IF;
                END IF;
            END IF;

            IF verb = 'add' THEN
                INSERT INTO public.order_change_action (
                    id, order_id, version, order_change_id, reference, reference_id, action, details,
                    amount, raw_amount, internal_note, claim_id
                ) VALUES (
                    action_id, placed.id, change.version, change.id,
                    CASE WHEN shipping THEN 'shipping_option' WHEN outbound THEN 'product_variant'
                         ELSE 'order_claim' END,
                    coalesce(catalog_id, entry.id),
                    CASE WHEN shipping THEN 'SHIPPING_ADD' WHEN outbound THEN 'ITEM_ADD'
                         WHEN lane = 'claim-items' THEN 'CLAIM_ITEM' ELSE 'RETURN_ITEM' END,
                    candidate, price_minor / 100, shop.raw(price_minor / 100), candidate->>'internal_note', entry.id
                );
            ELSE
                UPDATE public.order_change_action a
                SET details = candidate, amount = price_minor / 100, raw_amount = shop.raw(price_minor / 100),
                    internal_note = candidate->>'internal_note', updated_at = now()
                WHERE a.id = action_id;
            END IF;

            IF lane = 'claim-items' THEN
                PERFORM shop.claim_action_materialize(t, placed, entry.id, action_id, candidate);
            END IF;
        END LOOP;
    END IF;

    UPDATE public.order_claim c SET metadata = c.metadata || jsonb_build_object('version', expected + 1),
        updated_at = now() WHERE c.id = entry.id;
    RETURN shop.api_claims_get(t, who, rid, '', '', '{}'::jsonb);
END;
$$;

GRANT SELECT, INSERT ON public.order_change_action TO shop;
GRANT UPDATE (details, amount, raw_amount, internal_note, deleted_at, updated_at)
    ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;
GRANT SELECT, INSERT ON public.order_claim_item TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.order_claim_item TO shop;
GRANT SELECT (id, metadata, deleted_at) ON public.stock_location TO shop;
GRANT SELECT (id, metadata, deleted_at) ON public.shipping_option TO shop;
GRANT SELECT (shipping_option_id, price_set_id, deleted_at) ON public.shipping_option_price_set TO shop;

CREATE FUNCTION shop.api_claim_claim_items_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'claim-items', 'add')
$$;

CREATE FUNCTION shop.api_claim_claim_items_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'claim-items', 'edit')
$$;

CREATE FUNCTION shop.api_claim_claim_items_remove(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'claim-items', 'remove')
$$;

CREATE FUNCTION shop.api_claim_inbound_items_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'inbound/items', 'add')
$$;

CREATE FUNCTION shop.api_claim_inbound_items_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'inbound/items', 'edit')
$$;

CREATE FUNCTION shop.api_claim_inbound_items_remove(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'inbound/items', 'remove')
$$;

CREATE FUNCTION shop.api_claim_inbound_shipping_method_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'inbound/shipping-method', 'add')
$$;

CREATE FUNCTION shop.api_claim_inbound_shipping_method_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'inbound/shipping-method', 'edit')
$$;

CREATE FUNCTION shop.api_claim_inbound_shipping_method_remove(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'inbound/shipping-method', 'remove')
$$;

CREATE FUNCTION shop.api_claim_outbound_items_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'outbound/items', 'add')
$$;

CREATE FUNCTION shop.api_claim_outbound_items_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'outbound/items', 'edit')
$$;

CREATE FUNCTION shop.api_claim_outbound_items_remove(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'outbound/items', 'remove')
$$;

CREATE FUNCTION shop.api_claim_outbound_shipping_method_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'outbound/shipping-method', 'add')
$$;

CREATE FUNCTION shop.api_claim_outbound_shipping_method_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'outbound/shipping-method', 'edit')
$$;

CREATE FUNCTION shop.api_claim_outbound_shipping_method_remove(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claim_action_mutate(t, who, rid, sub_id, body, 'outbound/shipping-method', 'remove')
$$;
