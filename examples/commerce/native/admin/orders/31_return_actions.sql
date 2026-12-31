CREATE FUNCTION shop.admin_return_action_edit(t text, rid text, target text, body jsonb,
    lane text, verb text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    entry public.return := shop.admin_return_lock(t, rid);
    shipping boolean := lane = 'shipping-method';
    draft boolean := lane IN ('request-items', 'shipping-method');
    change_id text;
    saved public.order_change_action;
    line public.order_item;
    allowed text[] := ARRAY['internal_note', 'metadata', 'description'];
    batch jsonb;
    candidate jsonb;
    action_details jsonb;
    action_id text;
    action_reference_id text;
    reference_type text := CASE WHEN shipping THEN 'shipping_option' ELSE 'order_line_item' END;
    option_key text;
    currency text;
    action_amount numeric;
    quantity numeric;
    limit_quantity numeric;
    used_quantity numeric;
BEGIN
    PERFORM shop.admin_return_expect(entry);
    IF entry.metadata->>'admin_version' IS NULL
       OR shop.admin_return_status(entry) IS DISTINCT FROM (CASE WHEN draft THEN 'draft' ELSE 'receiving' END) THEN
        PERFORM shop.reject(409);
    END IF;

    SELECT c.id INTO change_id
    FROM public.order_change c
    WHERE c.return_id = rid AND c.order_id = entry.order_id
      AND c.change_type = 'return' AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    IF verb <> 'add' THEN
        SELECT a.* INTO saved
        FROM public.order_change_action a
        WHERE a.id = target AND a.order_change_id = change_id AND a.return_id = rid
          AND a.action = lane AND a.deleted_at IS NULL AND NOT a.applied;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF verb = 'remove' THEN
            UPDATE public.order_change_action
            SET deleted_at = now(), updated_at = now()
            WHERE id = saved.id;
            PERFORM shop.admin_return_touch(rid);
            RETURN shop.admin_return_get(t, rid);
        END IF;
    END IF;

    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF shipping THEN
        allowed := allowed || ARRAY['custom_amount'];
        IF verb = 'add' THEN allowed := array_append(allowed, 'shipping_option_id'); END IF;
        SELECT o.currency_code INTO currency FROM public."order" o WHERE o.id = entry.order_id;
    ELSE
        allowed := allowed || ARRAY['quantity', 'reason_id'];
        IF verb = 'add' THEN allowed := array_append(allowed, 'id'); END IF;
    END IF;

    IF verb = 'add' AND NOT shipping THEN
        IF body - 'items' <> '{}' OR jsonb_typeof(body->'items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        batch := body->'items';
    ELSE
        batch := jsonb_build_array(body);
    END IF;
    IF jsonb_array_length(batch) = 0 THEN PERFORM shop.reject(400); END IF;
    IF verb = 'add' AND jsonb_array_length(batch) + (
        SELECT count(*) FROM public.order_change_action a
        WHERE a.order_change_id = change_id AND a.return_id = rid AND a.deleted_at IS NULL
    ) > 100 THEN PERFORM shop.reject(409); END IF;

    FOR candidate IN SELECT value FROM jsonb_array_elements(batch) LOOP
        IF jsonb_typeof(candidate) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
        IF candidate - allowed <> '{}' OR EXISTS (
            SELECT FROM jsonb_each(candidate) AS member
            WHERE CASE
                WHEN member.key = 'metadata' THEN jsonb_typeof(member.value) <> 'object'
                WHEN member.key IN ('quantity', 'custom_amount') THEN
                    jsonb_typeof(member.value) <> 'number' OR member.value::text !~ '^[0-9]{1,9}$'
                ELSE jsonb_typeof(member.value) <> 'string'
                    OR octet_length(member.value #>> '{}') > 1024
            END
        ) THEN PERFORM shop.reject(400); END IF;

        IF verb = 'add' THEN
            action_id := shop.uid('ordchact_');
            action_details := candidate;
            IF NOT shipping THEN
                IF NOT candidate ? 'id' THEN PERFORM shop.reject(400); END IF;
                action_details := (candidate - 'id') || jsonb_build_object('item_id', candidate->'id');
            END IF;
        ELSE
            action_id := saved.id;
            action_details := saved.details || candidate;
        END IF;

        IF shipping THEN
            option_key := action_details->>'shipping_option_id';
            IF option_key IS NULL THEN PERFORM shop.reject(400); END IF;
            SELECT option.id, p.amount INTO action_reference_id, action_amount
            FROM public.shipping_option option
            JOIN public.shipping_option_price_set link ON link.shipping_option_id = option.id
                AND link.deleted_at IS NULL
            JOIN public.price p ON p.price_set_id = link.price_set_id AND p.currency_code = currency
                AND p.deleted_at IS NULL AND p.price_list_id IS NULL
                AND p.min_quantity IS NULL AND p.max_quantity IS NULL
                AND coalesce(p.rules_count, 0) = 0
            WHERE option.id IN (option_key, shop.pid(t, option_key))
              AND option.metadata->>'tenant' = t AND option.deleted_at IS NULL
            ORDER BY (option.id = option_key) DESC, p.id
            LIMIT 1;
            IF NOT FOUND AND option_key = 'ground' THEN
                -- Ground is part of the native store's shared USD shipping policy.
                SELECT o->>'id', (o->>'amount')::numeric / 100 INTO action_reference_id, action_amount
                FROM jsonb_array_elements(shop.options_list(t, '', '', '{}')->'shipping_options') o
                WHERE o->>'id' = option_key AND currency = 'usd';
            END IF;
            IF action_amount IS NULL AND entry.metadata->>'store_request'='true' THEN
                RAISE SQLSTATE 'BC442' USING MESSAGE=(SELECT name FROM public.shipping_option WHERE id=shop.pid(t,option_key));
            END IF;
            IF action_amount IS NULL THEN PERFORM shop.reject(404); END IF;
            action_amount := coalesce((action_details->>'custom_amount')::numeric / 100, action_amount);
            action_details := action_details || jsonb_build_object('amount', trim_scale(action_amount * 100));
        ELSE
            quantity := (action_details->>'quantity')::numeric;
            IF quantity IS NULL OR quantity NOT BETWEEN 1 AND 99 THEN PERFORM shop.reject(400); END IF;
            IF action_details ? 'reason_id' AND NOT EXISTS (
                SELECT FROM public.return_reason r
                WHERE r.id = action_details->>'reason_id' AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
            ) THEN PERFORM shop.reject(404); END IF;

            IF verb = 'add' THEN
                -- Accept the example's product key or an exact Medusa order line ID.
                SELECT i.* INTO line
                FROM public.order_item i
                JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
                WHERE i.order_id = entry.order_id AND i.version = entry.order_version AND i.deleted_at IS NULL
                  AND (l.id = action_details->>'item_id' OR l.product_id = shop.pid(t, action_details->>'item_id'))
                ORDER BY (l.id = action_details->>'item_id') DESC, i.id
                LIMIT 1;
                IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
                action_reference_id := line.item_id;
            ELSE
                action_reference_id := saved.reference_id;
                SELECT i.* INTO line
                FROM public.order_item i
                WHERE i.order_id = entry.order_id AND i.version = entry.order_version
                  AND i.item_id = action_reference_id AND i.deleted_at IS NULL;
                IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
            END IF;

            IF draft THEN
                limit_quantity := least(line.quantity, CASE WHEN entry.metadata->>'store_request'='true'
                    THEN line.fulfilled_quantity ELSE line.delivered_quantity END)
                    - line.return_requested_quantity - line.return_received_quantity
                    - line.return_dismissed_quantity - line.written_off_quantity;
            ELSE
                SELECT coalesce(sum((a.details->>'quantity')::numeric), 0) INTO limit_quantity
                FROM public.order_change_action a
                WHERE a.order_change_id = change_id AND a.return_id = rid AND a.action = 'request-items'
                  AND a.reference_id = action_reference_id AND a.deleted_at IS NULL;
            END IF;
            SELECT coalesce(sum((a.details->>'quantity')::numeric), 0) INTO used_quantity
            FROM public.order_change_action a
            WHERE a.order_change_id = change_id AND a.return_id = rid AND a.reference_id = action_reference_id
              AND a.deleted_at IS NULL AND a.id <> action_id
              AND (a.action = lane OR (NOT draft AND a.action IN ('receive-items', 'dismiss-items')));
            IF used_quantity + quantity > limit_quantity THEN PERFORM shop.reject(409); END IF;
        END IF;

        IF verb = 'add' THEN
            INSERT INTO public.order_change_action (
                id, order_id, version, order_change_id, return_id, action, reference,
                reference_id, details, amount, raw_amount, internal_note
            ) VALUES (
                action_id, entry.order_id, entry.order_version, change_id, rid, lane, reference_type,
                action_reference_id, action_details, action_amount, shop.raw(action_amount), action_details->>'internal_note'
            );
        ELSE
            UPDATE public.order_change_action
            SET details = action_details, amount = action_amount,
                raw_amount = shop.raw(action_amount),
                internal_note = action_details->>'internal_note', updated_at = now()
            WHERE id = action_id;
        END IF;
    END LOOP;

    PERFORM shop.admin_return_touch(rid);
    RETURN shop.admin_return_get(t, rid);
END;
$$;

GRANT SELECT ON public.order_change_action TO shop;
GRANT SELECT (id, metadata, deleted_at) ON public.shipping_option TO shop;
GRANT SELECT (shipping_option_id, price_set_id, deleted_at) ON public.shipping_option_price_set TO shop;
GRANT INSERT (id, order_id, version, order_change_id, return_id, action, reference,
    reference_id, details, amount, raw_amount, internal_note) ON public.order_change_action TO shop;
GRANT UPDATE (details, amount, raw_amount, internal_note, deleted_at, updated_at) ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;

CREATE FUNCTION shop.api_return_request_items_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'request-items', 'add')
$$;

CREATE FUNCTION shop.api_return_request_items_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'request-items', 'edit')
$$;

CREATE FUNCTION shop.api_return_request_items_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'request-items', 'remove')
$$;

CREATE FUNCTION shop.api_return_receive_items_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'receive-items', 'add')
$$;

CREATE FUNCTION shop.api_return_receive_items_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'receive-items', 'edit')
$$;

CREATE FUNCTION shop.api_return_receive_items_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'receive-items', 'remove')
$$;

CREATE FUNCTION shop.api_return_dismiss_items_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'dismiss-items', 'add')
$$;

CREATE FUNCTION shop.api_return_dismiss_items_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'dismiss-items', 'edit')
$$;

CREATE FUNCTION shop.api_return_dismiss_items_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'dismiss-items', 'remove')
$$;

CREATE FUNCTION shop.api_return_shipping_method_add(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'shipping-method', 'add')
$$;

CREATE FUNCTION shop.api_return_shipping_method_edit(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'shipping-method', 'edit')
$$;

CREATE FUNCTION shop.api_return_shipping_method_remove(
    t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_return_action_edit(t, rid, sub_id, body, 'shipping-method', 'remove')
$$;

-- Store requests run the same order change and inventory accounting as Admin
-- in one transaction. The return version is local to this locked workflow.
CREATE FUNCTION shop.store_return_items(t text, who text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog SET shop.expected='' AS $$
DECLARE
    shipping jsonb := body->'return_shipping';
    option_key text := shipping->>'option_id';
    option_row public.shipping_option;
    request_items jsonb;
    result jsonb;
    return_key text;
    response_items jsonb;
BEGIN
    IF body - ARRAY['order_id','items','return_shipping'] <> '{}'
       OR jsonb_typeof(body->'items') IS DISTINCT FROM 'array'
       OR jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string'
       OR (shipping IS NOT NULL AND (jsonb_typeof(shipping) <> 'object'
           OR shipping - ARRAY['option_id','price'] <> '{}'
           OR jsonb_typeof(shipping->'option_id') IS DISTINCT FROM 'string'))
    THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(body->'items') NOT BETWEEN 1 AND 99 OR EXISTS (
        SELECT FROM jsonb_array_elements(body->'items') item
        WHERE jsonb_typeof(item)<>'object' OR item-ARRAY['id','quantity','reason_id','note']<>'{}'
          OR jsonb_typeof(item->'id') IS DISTINCT FROM 'string'
          OR jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number'
    ) THEN PERFORM shop.reject(400); END IF;

    result:=shop.return_begin(t,who,jsonb_build_object('order_id',body->'order_id'),true);
    return_key:=result#>>'{return,id}';
    SELECT jsonb_agg((item-'note') || CASE WHEN item ? 'note'
        THEN jsonb_build_object('internal_note',item->'note') ELSE '{}'::jsonb END ORDER BY n)
    INTO request_items FROM jsonb_array_elements(body->'items') WITH ORDINALITY rows(item,n);
    PERFORM set_config('shop.expected',result#>>'{return,version}',true);
    result:=shop.admin_return_action_edit(t,return_key,'',jsonb_build_object('items',request_items),'request-items','add');
    IF shipping IS NOT NULL THEN
        SELECT * INTO option_row FROM public.shipping_option o
        WHERE o.id=shop.pid(t,option_key) AND o.deleted_at IS NULL AND o.metadata->>'tenant'=t;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF NOT coalesce((SELECT r.operator='eq' AND r.value IN ('true'::jsonb,'"true"'::jsonb)
            FROM public.shipping_option_rule r WHERE r.shipping_option_id=option_row.id
              AND r.deleted_at IS NULL AND r.attribute='is_return' ORDER BY r.id LIMIT 1),
            option_row.metadata->>'is_return'='true',false)
        THEN RAISE SQLSTATE 'BC441' USING MESSAGE=option_key; END IF;
        PERFORM set_config('shop.expected',result#>>'{return,version}',true);
        result:=shop.admin_return_action_edit(t,return_key,'',
            jsonb_build_object('shipping_option_id',option_key) || CASE WHEN shipping ? 'price'
                THEN jsonb_build_object('custom_amount',shipping->'price') ELSE '{}'::jsonb END,
            'shipping-method','add');
    END IF;
    PERFORM set_config('shop.expected',result#>>'{return,version}',true);
    result:=shop.admin_return_transition(t,who,return_key,'request','{}');
    SELECT jsonb_agg(jsonb_build_object('id',i.id,'item_id',i.item_id,'quantity',i.quantity,
        'reason_id',i.reason_id,'note',i.note) ORDER BY i.id) INTO response_items
    FROM public.return_item i WHERE i.return_id=return_key AND i.deleted_at IS NULL;
    RETURN jsonb_build_object('return',jsonb_build_object('id',return_key,'order_id',body->'order_id',
        'status',result#>'{return,status}','items',response_items,'shipping_methods',result#>'{order_preview,shipping_methods}'));
END $$;
