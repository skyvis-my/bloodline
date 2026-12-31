CREATE FUNCTION shop.edit_action_input(data jsonb, allowed text[]) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object' OR data - allowed <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(data) WHERE CASE
        WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
        WHEN key IN ('quantity', 'custom_amount') THEN
            jsonb_typeof(value) <> 'number' OR value::text !~ '^[0-9]{1,9}(\.[0-9]{1,3})?$'
        WHEN key = 'unit_price' THEN value <> 'null'
            AND (jsonb_typeof(value) <> 'number' OR value::text !~ '^[0-9]{1,9}$')
        ELSE jsonb_typeof(value) <> 'string' OR octet_length(value::text) > 1026 END
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    IF data ? 'quantity' AND (data->>'quantity')::numeric NOT BETWEEN 1 AND 99 THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.edit_stage_item(
    placed public."order", change public.order_change, op text, target text, data jsonb
) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    tenant text := placed.metadata->>'tenant';
    allowed text[] := ARRAY['quantity', 'unit_price', 'metadata', 'internal_note'];
    action_row public.order_change_action;
    catalog_line record;
    existing_line record;
    details jsonb;
    action_kind text;
    action_ref text;
    action_ref_id text;
BEGIN
    IF op = 'add' THEN
        IF data - 'items' <> '{}' OR jsonb_typeof(data->'items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(data->'items') <> 1 THEN PERFORM shop.reject(400); END IF;
        data := data->'items'->0;
        PERFORM shop.edit_action_input(data, allowed || ARRAY['variant_id', 'product_id']);
        IF (data ? 'variant_id') = (data ? 'product_id') THEN PERFORM shop.reject(400); END IF;

        SELECT p.id AS physical_product, p.metadata->>'external_id' AS external_product,
            v.id AS variant_id,
            CASE WHEN data ? 'variant_id' THEN v.title ELSE p.title END AS title,
            trim_scale(price.amount * 100) AS unit_price
        INTO catalog_line
        FROM public.product p
        JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
        JOIN public.product_variant_price_set link ON link.variant_id = v.id AND link.deleted_at IS NULL
        JOIN public.price_set ps ON ps.id = link.price_set_id AND ps.deleted_at IS NULL
        JOIN public.price price ON price.price_set_id = ps.id AND price.deleted_at IS NULL
            AND price.currency_code = placed.currency_code AND price.price_list_id IS NULL
            AND coalesce(price.rules_count, 0) = 0
        WHERE p.metadata->>'tenant' = tenant AND p.deleted_at IS NULL
          AND (v.id = data->>'variant_id' OR (
              p.metadata->>'external_id' = data->>'product_id'
              AND p.id = shop.pid(tenant, data->>'product_id') AND v.id = 'variant_' || p.id))
        ORDER BY price.id
        LIMIT 1;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

        IF EXISTS (
            SELECT FROM public.order_item i
            JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
            WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
              AND l.product_id = catalog_line.physical_product
        ) OR EXISTS (
            SELECT FROM public.order_change_action a
            WHERE a.order_change_id = change.id AND a.deleted_at IS NULL
              AND a.action IN ('ITEM_ADD', 'ITEM_UPDATE') AND a.details->>'item_id' = catalog_line.external_product
        ) THEN
            PERFORM shop.reject(409);
        END IF;
        action_kind := 'ITEM_ADD';
        action_ref := 'product_variant';
        action_ref_id := catalog_line.variant_id;
        details := jsonb_build_object('type', 'item', 'item_id', catalog_line.external_product,
            'product_id', catalog_line.external_product, 'title', catalog_line.title,
            'quantity', coalesce(data->'quantity', '1'::jsonb),
            'unit_price', coalesce(nullif(data->'unit_price', 'null'::jsonb), to_jsonb(catalog_line.unit_price)));
    ELSIF op = 'set' THEN
        IF jsonb_typeof(data->'quantity') = 'number' AND (data->>'quantity')::numeric = 0 THEN
            -- Medusa treats a zero quantity as removing the line. Stage it as a
            -- removal marker so the apply pass drops the line instead of repricing it.
            data := data - 'quantity';
            PERFORM shop.edit_action_input(data, allowed || ARRAY['removed']);
            data := data || jsonb_build_object('quantity', 0, 'removed', true);
        ELSE
            PERFORM shop.edit_action_input(data, allowed);
        END IF;
        SELECT i.item_id, trim_scale(i.quantity) AS quantity,
            trim_scale(coalesce(i.unit_price, l.unit_price) * 100) AS unit_price
        INTO existing_line
        FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        LEFT JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = tenant
        WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
          AND (l.id = target OR p.metadata->>'external_id' = target)
        ORDER BY (l.id = target) DESC, i.id
        LIMIT 1;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

        SELECT a.* INTO action_row FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.deleted_at IS NULL
          AND a.action = 'ITEM_UPDATE' AND a.reference_id = existing_line.item_id
          AND a.details->'removed' IS DISTINCT FROM 'true'::jsonb
        ORDER BY a.ordering DESC LIMIT 1;
        IF FOUND THEN
            UPDATE public.order_change_action a
            SET details = (CASE WHEN data ? 'quantity' THEN a.details - 'removed' ELSE a.details END) || data,
                internal_note = coalesce(data->>'internal_note', a.internal_note),
                updated_at = statement_timestamp()
            WHERE a.id = action_row.id;
            RETURN;
        END IF;

        action_kind := 'ITEM_UPDATE';
        action_ref := 'order_line_item';
        action_ref_id := existing_line.item_id;
        details := jsonb_build_object('type', 'item', 'item_id', target,
            'quantity', existing_line.quantity, 'unit_price', existing_line.unit_price) || data;
    ELSE
        PERFORM shop.edit_action_input(data, CASE WHEN op = 'drop' THEN ARRAY[]::text[] ELSE allowed END);
        SELECT a.* INTO action_row FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.id = target
          AND a.action IN ('ITEM_ADD', 'ITEM_UPDATE') AND a.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

        IF op = 'drop' AND action_row.action = 'ITEM_ADD' THEN
            UPDATE public.order_change_action SET deleted_at = statement_timestamp(),
                updated_at = statement_timestamp() WHERE id = action_row.id;
            RETURN;
        END IF;
        IF op = 'drop' THEN
            data := '{"removed":true}';
        ELSIF action_row.action = 'ITEM_UPDATE' AND data ? 'unit_price' THEN
            PERFORM shop.reject(400);
        END IF;

        UPDATE public.order_change_action a
        SET details = a.details || data, internal_note = coalesce(data->>'internal_note', a.internal_note),
            updated_at = statement_timestamp()
        WHERE a.id = action_row.id;
        RETURN;
    END IF;

    IF (SELECT count(*) FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.deleted_at IS NULL) >= 20 THEN
        PERFORM shop.reject(409);
    END IF;
    action_row.id := shop.uid('act_');
    INSERT INTO public.order_change_action
        (id, order_id, version, order_change_id, reference, reference_id, action, details, internal_note)
    VALUES (action_row.id, placed.id, change.version, change.id, action_ref, action_ref_id, action_kind,
        details || jsonb_build_object('action_id', action_row.id), data->>'internal_note');
END;
$$;

CREATE FUNCTION shop.edit_stage_shipping(
    placed public."order", change public.order_change, op text, target text, data jsonb
) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    tenant text := placed.metadata->>'tenant';
    action_row public.order_change_action;
    option_key text := data->>'shipping_option_id';
    option_row record;
    cents numeric;
    action_details jsonb;
BEGIN
    IF op = 'drop' THEN
        PERFORM shop.edit_action_input(data, ARRAY[]::text[]);
        UPDATE public.order_change_action a SET deleted_at = statement_timestamp(),
            updated_at = statement_timestamp()
        WHERE a.order_change_id = change.id AND a.id = target
          AND a.action = 'SHIPPING_ADD' AND a.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        RETURN;
    END IF;

    PERFORM shop.edit_action_input(data, ARRAY['shipping_option_id', 'custom_amount',
        'internal_note', 'description', 'metadata']);
    IF option_key IS NULL OR octet_length(option_key) NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;
    -- Shipping-option prices use the API's minor-unit amount.
    SELECT o.id, trim_scale(pr.amount) AS amount INTO option_row
    FROM public.shipping_option o
    JOIN public.shipping_option_price_set link ON link.shipping_option_id = o.id AND link.deleted_at IS NULL
    JOIN public.price_set ps ON ps.id = link.price_set_id AND ps.deleted_at IS NULL
    JOIN public.price pr ON pr.price_set_id = ps.id AND pr.deleted_at IS NULL
        AND pr.currency_code = placed.currency_code AND pr.price_list_id IS NULL
        AND coalesce(pr.rules_count, 0) = 0
    WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = tenant
      AND (o.id = option_key OR o.id = shop.pid(tenant, option_key)
           OR o.metadata->>'external_id' = option_key)
    ORDER BY (o.id = option_key) DESC, o.id, pr.id LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    cents := coalesce((data->>'custom_amount')::numeric, option_row.amount);
    action_details := (data - 'custom_amount') || jsonb_build_object('amount', cents);

    IF op = 'add' THEN
        IF EXISTS (SELECT FROM public.order_change_action a WHERE a.order_change_id = change.id
            AND a.action = 'SHIPPING_ADD' AND a.deleted_at IS NULL)
           OR (SELECT count(*) FROM public.order_change_action a
               WHERE a.order_change_id = change.id AND a.deleted_at IS NULL) >= 20 THEN
            PERFORM shop.reject(409);
        END IF;

        action_row.id := shop.uid('act_');
        INSERT INTO public.order_change_action
            (id, order_id, version, order_change_id, reference, reference_id, action, details,
             amount, raw_amount, internal_note)
        VALUES (action_row.id, placed.id, change.version, change.id, 'shipping_option', option_row.id,
            'SHIPPING_ADD', action_details || jsonb_build_object('type', 'ship',
                'action_id', action_row.id, 'method_id', shop.uid('ship_')),
            cents / 100, shop.raw(cents / 100), data->>'internal_note');
        RETURN;
    END IF;

    UPDATE public.order_change_action a
    SET details = a.details || action_details || '{"removed":false}'::jsonb,
        reference_id = option_row.id, amount = cents / 100, raw_amount = shop.raw(cents / 100),
        internal_note = coalesce(data->>'internal_note', a.internal_note), updated_at = statement_timestamp()
    WHERE a.order_change_id = change.id AND a.action = 'SHIPPING_ADD' AND a.deleted_at IS NULL
      AND CASE WHEN op = 'set' THEN a.details->>'method_id' = target ELSE a.id = target END;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
END;
$$;

CREATE FUNCTION shop.edit_stage(t text, rid text, target text, kind text, op text, data jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change;
    placed public."order";
BEGIN
    IF rid COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        OR (op <> 'add' AND target COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$') THEN
        PERFORM shop.reject(404);
    END IF;
    IF shop.edits_expected() < 1 OR (op = 'drop' AND shop.edits_body_present()) THEN
        PERFORM shop.reject(400);
    END IF;

    change := shop.edit_locked(t, rid);
    PERFORM shop.edit_expect(change);
    IF change.status <> 'pending' THEN PERFORM shop.reject(409); END IF;
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = change.order_id AND o.deleted_at IS NULL AND o.metadata->>'tenant' = t;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF kind = 'item' THEN
        PERFORM shop.edit_stage_item(placed, change, op, target, data);
    ELSE
        PERFORM shop.edit_stage_shipping(placed, change, op, target, data);
    END IF;

    UPDATE public.order_change c
    SET metadata = jsonb_set(c.metadata, '{version}', to_jsonb((c.metadata->>'version')::bigint + 1)),
        updated_at = statement_timestamp()
    WHERE c.id = change.id
    RETURNING c.* INTO change;

    RETURN shop.edit_document(change);
END;
$$;

CREATE FUNCTION shop.api_order_actions_items_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'item', 'add', body)
$$;

CREATE FUNCTION shop.api_order_actions_items_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'item', 'edit', body)
$$;

CREATE FUNCTION shop.api_order_actions_items_drop(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'item', 'drop', body)
$$;

CREATE FUNCTION shop.api_order_actions_items_item(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'item', 'set', body)
$$;

CREATE FUNCTION shop.api_order_actions_ship_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'ship', 'add', body)
$$;

CREATE FUNCTION shop.api_order_actions_ship_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'ship', 'edit', body)
$$;

CREATE FUNCTION shop.api_order_actions_ship_drop(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'ship', 'drop', body)
$$;

CREATE FUNCTION shop.api_order_actions_ship_method(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.edit_stage(t, rid, sub_id, 'ship', 'set', body)
$$;

GRANT SELECT, INSERT ON public.order_change_action TO shop;
GRANT UPDATE (details, reference_id, amount, raw_amount, internal_note, updated_at, deleted_at)
    ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;
GRANT SELECT ON public.shipping_option, public.shipping_option_price_set TO shop;
