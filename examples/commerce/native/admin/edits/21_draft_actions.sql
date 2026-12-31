GRANT SELECT ON public.promotion TO shop;
GRANT SELECT, INSERT ON public.order_change_action TO shop;
GRANT UPDATE (action, details, amount, raw_amount, internal_note, updated_at, deleted_at, applied)
    ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;

CREATE FUNCTION shop.draft_promotion_id(t text, wanted_code text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT p.id FROM public.promotion p
    WHERE coalesce(p.metadata #>> '{_bloodline,tenant}', p.metadata->>'tenant') = t
      AND p.deleted_at IS NULL AND p.status = 'active'
      AND coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = wanted_code
    ORDER BY p.id LIMIT 1;
$$;

CREATE FUNCTION shop.draft_promo_codes(t text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    codes jsonb := coalesce(body->'promo_codes', '[]'::jsonb);
BEGIN
    IF jsonb_typeof(codes) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(codes) = 0 THEN
        RETURN codes;
    END IF;
    IF jsonb_array_length(codes) <> 1 OR jsonb_typeof(codes->0) IS DISTINCT FROM 'string'
        OR octet_length(codes->>0) NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;

    IF shop.draft_promotion_id(t, codes->>0) IS NULL THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN codes;
END;
$$;

-- A change stores its projection for reads and individual actions for editing and reversal.
CREATE FUNCTION shop.save_draft_action(
    parent public.order_change, action_id text, kind text, subject text, verb text,
    details jsonb, amount numeric
) RETURNS void LANGUAGE sql SET search_path = pg_catalog AS $$
    INSERT INTO public.order_change_action AS a
        (id, order_id, version, order_change_id, reference, reference_id, action, details,
         amount, raw_amount, internal_note)
    VALUES (action_id, parent.order_id, parent.version, parent.id, kind, subject, verb,
            details, amount / 100, shop.raw(amount / 100), details->>'internal_note')
    ON CONFLICT (id) DO UPDATE
        SET action = excluded.action, details = excluded.details, amount = excluded.amount,
            raw_amount = excluded.raw_amount, internal_note = excluded.internal_note, updated_at = now()
        WHERE a.order_change_id = parent.id AND a.order_id = parent.order_id
            AND a.reference = kind AND a.reference_id = subject AND a.deleted_at IS NULL;
$$;

-- Replace the entry in place, append a new entry, or drop the entry when replacement is SQL NULL.
CREATE FUNCTION shop.draft_replace_entry(entries jsonb, entry_id text, replacement jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(value ORDER BY position), '[]'::jsonb)
    FROM (
        SELECT CASE WHEN entry->>'id' = entry_id THEN replacement ELSE entry END AS value, position
        FROM jsonb_array_elements(entries) WITH ORDINALITY AS e(entry, position)
        UNION ALL
        SELECT replacement, jsonb_array_length(entries) + 1
        WHERE NOT EXISTS (SELECT FROM jsonb_array_elements(entries) AS e WHERE e->>'id' = entry_id)
    ) ordered
    WHERE value IS NOT NULL;
$$;

CREATE FUNCTION shop.draft_item_action(
    t text, placed public."order", parent public.order_change, op text, target text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    items jsonb := parent.metadata->'items';
    base jsonb;
    line jsonb;
    patch jsonb;
    picked public.order_change_action;
    action_id text;
    line_id text;
    verb text;
BEGIN
    IF op = 'add' THEN
        IF body - 'items' <> '{}'::jsonb OR jsonb_typeof(body->'items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'items') = 0
            OR jsonb_array_length(items) + jsonb_array_length(body->'items') > 20 THEN
            PERFORM shop.reject(400);
        END IF;
        FOR patch IN SELECT value FROM jsonb_array_elements(body->'items') LOOP
            line := shop.draft_line(t, placed.currency_code, placed.sales_channel_id, patch);
            IF EXISTS (SELECT FROM jsonb_array_elements(items) e WHERE e->>'_variant' = line->>'_variant') THEN
                PERFORM shop.reject(409);
            END IF;
            action_id := shop.uid('ordchact_');
            line := line || jsonb_build_object('action_id', action_id);
            PERFORM shop.save_draft_action(parent, action_id, 'order_line_item', line->>'id', 'ITEM_ADD',
                line, (line->>'unit_price')::numeric);
            items := items || line;
        END LOOP;
        RETURN jsonb_set(parent.metadata, '{items}', items);
    END IF;

    IF op = 'set' THEN
        SELECT e INTO line FROM jsonb_array_elements(items) e WHERE e->>'id' = target;
        IF NOT FOUND THEN
            SELECT e INTO line FROM jsonb_array_elements(items) e WHERE e->>'product_id' = target
            ORDER BY e->>'id' LIMIT 1;
        END IF;
        IF line IS NULL THEN
            SELECT e INTO line FROM jsonb_array_elements(shop.draft_snapshot(placed)->'items') e
            WHERE e->>'id' = target OR e->>'product_id' = target
            ORDER BY (e->>'id' = target) DESC LIMIT 1;
        END IF;
        IF line IS NULL THEN PERFORM shop.reject(404); END IF;
        line_id := line->>'id';
        SELECT * INTO picked FROM public.order_change_action a
        WHERE a.order_change_id = parent.id AND a.order_id = placed.id AND a.deleted_at IS NULL
          AND a.reference = 'order_line_item' AND a.reference_id = line_id;
        IF FOUND THEN line := picked.details; END IF;
    ELSE
        SELECT * INTO picked FROM public.order_change_action a
        WHERE a.id = target AND a.order_change_id = parent.id AND a.order_id = placed.id
            AND a.reference = 'order_line_item' AND a.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        line := picked.details;
        line_id := picked.reference_id;
    END IF;

    IF op = 'remove' THEN
        SELECT e INTO base FROM jsonb_array_elements(shop.draft_snapshot(placed)->'items') e
        WHERE e->>'id' = line_id;
        IF base IS NOT NULL AND jsonb_array_length(items) >= 20 AND NOT EXISTS (
            SELECT FROM jsonb_array_elements(items) e WHERE e->>'id' = line_id
        ) THEN PERFORM shop.reject(400); END IF;
        IF EXISTS (
            SELECT FROM jsonb_array_elements(items) e
            WHERE e->>'id' <> line_id AND e->>'_variant' = base->>'_variant'
        ) THEN PERFORM shop.reject(409); END IF;
        UPDATE public.order_change_action SET deleted_at = now(), updated_at = now() WHERE id = picked.id;
        RETURN jsonb_set(parent.metadata, '{items}', shop.draft_replace_entry(items, line_id, base));
    END IF;

    IF body - ARRAY['quantity','unit_price','compare_at_unit_price','internal_note','metadata'] <> '{}'::jsonb
        OR (op = 'edit' AND body ? 'metadata')
        OR coalesce((body->'quantity')::text, '') !~ '^[0-9]{1,2}$'
        OR EXISTS (
            SELECT FROM jsonb_each(body) AS f
            WHERE (key IN ('unit_price','compare_at_unit_price') AND value <> 'null'::jsonb
                AND value::text !~ '^[0-9]{1,9}$')
               OR (key = 'metadata' AND jsonb_typeof(value) NOT IN ('object','null'))
               OR (key = 'internal_note' AND (jsonb_typeof(value) <> 'string'
                    OR octet_length(value#>>'{}') NOT BETWEEN 1 AND 512))
        ) THEN PERFORM shop.reject(400); END IF;

    IF body->'quantity' <> '0'::jsonb AND jsonb_array_length(items) >= 20 AND NOT EXISTS (
        SELECT FROM jsonb_array_elements(items) e WHERE e->>'id' = line_id
    ) THEN PERFORM shop.reject(400); END IF;
    IF body->'quantity' <> '0'::jsonb AND EXISTS (
        SELECT FROM jsonb_array_elements(items) e
        WHERE e->>'id' <> line_id AND e->>'_variant' = line->>'_variant'
    ) THEN PERFORM shop.reject(409); END IF;

    action_id := coalesce(picked.id, shop.uid('ordchact_'));
    IF body->'unit_price' = 'null'::jsonb THEN
        body := body || jsonb_build_object('unit_price', coalesce(line->'_base_price', '0'::jsonb));
    END IF;
    IF jsonb_typeof(body->'metadata') = 'object' THEN
        body := jsonb_set(body, '{metadata}', coalesce(nullif(line->'metadata', 'null'::jsonb), '{}'::jsonb) || (body->'metadata'));
    END IF;
    line := line || body || jsonb_build_object('action_id', action_id);
    verb := CASE
        WHEN line->>'quantity' = '0' THEN 'ITEM_REMOVE'
        WHEN picked.action = 'ITEM_ADD' THEN 'ITEM_ADD'
        ELSE 'ITEM_UPDATE'
    END;
    PERFORM shop.save_draft_action(parent, action_id, 'order_line_item', line_id, verb,
        line, (line->>'unit_price')::numeric);
    IF line->>'quantity' = '0' THEN line := NULL; END IF;
    RETURN jsonb_set(parent.metadata, '{items}', shop.draft_replace_entry(items, line_id, line));
END;
$$;

CREATE FUNCTION shop.draft_ship_action(
    t text, placed public."order", parent public.order_change, op text, target text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    methods jsonb := parent.metadata->'shipping_methods';
    method jsonb;
    patch jsonb;
    resolved jsonb;
    picked public.order_change_action;
    action_id text;
    method_id text;
BEGIN
    IF op = 'add' THEN
        IF methods <> '[]'::jsonb THEN PERFORM shop.reject(409); END IF;
    ELSIF op IN ('edit','remove') THEN
        SELECT * INTO picked FROM public.order_change_action a
        WHERE a.id = target AND a.order_change_id = parent.id AND a.order_id = placed.id
          AND a.reference = 'order_shipping_method' AND a.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        method := picked.details;
        method_id := picked.reference_id;
    ELSE
        SELECT e INTO method FROM jsonb_array_elements(methods) e WHERE e->>'id' = target;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        method_id := method->>'id';
        SELECT * INTO picked FROM public.order_change_action a
        WHERE a.order_change_id = parent.id AND a.order_id = placed.id AND a.reference_id = method_id
          AND a.reference = 'order_shipping_method' AND a.deleted_at IS NULL;
    END IF;

    IF op = 'remove' THEN
        SELECT e INTO method FROM jsonb_array_elements(shop.draft_snapshot(placed)->'shipping_methods') e
        WHERE e->>'id' = method_id;
        IF method IS NOT NULL AND EXISTS (
            SELECT FROM jsonb_array_elements(methods) e WHERE e->>'id' <> method_id
        ) THEN PERFORM shop.reject(409); END IF;
        UPDATE public.order_change_action SET deleted_at = now(), updated_at = now() WHERE id = picked.id;
        RETURN jsonb_set(parent.metadata, '{shipping_methods}', shop.draft_replace_entry(methods, method_id, method));
    END IF;

    action_id := coalesce(picked.id, shop.uid('ordchact_'));
    IF op = 'drop' THEN
        PERFORM shop.save_draft_action(parent, action_id, 'order_shipping_method', method_id,
            'SHIPPING_REMOVE', method, NULL);
        RETURN jsonb_set(parent.metadata, '{shipping_methods}', '[]'::jsonb);
    END IF;

    IF body = '{}'::jsonb
        OR body - ARRAY['shipping_option_id','custom_amount','description','internal_note','metadata'] <> '{}'::jsonb
        OR (op = 'set' AND body ?| ARRAY['description','metadata'])
        OR (op IN ('add','edit') AND NOT body ? 'shipping_option_id')
        OR EXISTS (
            SELECT FROM jsonb_each(body)
            WHERE (key = 'shipping_option_id' AND (jsonb_typeof(value) <> 'string'
                    OR value#>>'{}' !~ '^[a-zA-Z0-9_:-]{1,64}$'))
               OR (key = 'custom_amount' AND (value <> 'null'::jsonb OR op <> 'edit')
                    AND value::text !~ '^[0-9]{1,9}$')
               OR (key = 'metadata' AND (value <> 'null'::jsonb OR op = 'add')
                    AND jsonb_typeof(value) <> 'object')
               OR (key IN ('description','internal_note') AND (value <> 'null'::jsonb OR op = 'add')
                    AND (jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') NOT BETWEEN 1
                        AND CASE WHEN key = 'description' THEN 256 ELSE 512 END))
        ) THEN PERFORM shop.reject(400); END IF;

    SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb) INTO patch
    FROM jsonb_each(coalesce(method, '{}'::jsonb) || body)
    WHERE key IN ('shipping_option_id','custom_amount','description','internal_note','metadata')
        AND value <> 'null'::jsonb;
    resolved := shop.draft_shipping(t, placed.currency_code, patch);
    method_id := coalesce(method_id, resolved->>'id');
    resolved := resolved || jsonb_build_object('id', method_id, 'action_id', action_id);
    PERFORM shop.save_draft_action(parent, action_id, 'order_shipping_method', method_id,
        CASE WHEN op = 'set' THEN 'SHIPPING_UPDATE' ELSE 'SHIPPING_ADD' END,
        resolved, (resolved->>'amount')::numeric);
    RETURN jsonb_set(parent.metadata, '{shipping_methods}', jsonb_build_array(resolved));
END;
$$;

CREATE FUNCTION shop.draft_action(t text, rid text, target text, body jsonb, kind text, op text) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    parent public.order_change := shop.draft_edit(placed);
    work jsonb;
    codes jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR (target <> '' AND target !~ '^[a-zA-Z0-9_:-]{1,64}$') THEN PERFORM shop.reject(400); END IF;
    IF parent.status <> 'pending' THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.draft_check_revision(placed);

    CASE kind
        WHEN 'item' THEN work := shop.draft_item_action(t, placed, parent, op, target, body);
        WHEN 'ship' THEN work := shop.draft_ship_action(t, placed, parent, op, target, body);
        WHEN 'promo' THEN
            codes := body->'promo_codes';
            IF body - 'promo_codes' <> '{}'::jsonb OR jsonb_typeof(codes) IS DISTINCT FROM 'array' THEN
                PERFORM shop.reject(400);
            END IF;
            IF jsonb_array_length(codes) <> 1 OR jsonb_typeof(codes->0) IS DISTINCT FROM 'string'
                OR octet_length(codes->>0) NOT BETWEEN 1 AND 64 THEN PERFORM shop.reject(400); END IF;
            IF op = 'add' THEN
                IF parent.metadata->'promo_codes' <> '[]'::jsonb THEN PERFORM shop.reject(409); END IF;
                codes := shop.draft_promo_codes(t, body);
            ELSE
                IF parent.metadata->'promo_codes' IS DISTINCT FROM codes THEN PERFORM shop.reject(404); END IF;
                codes := '[]'::jsonb;
            END IF;
            work := jsonb_set(parent.metadata, '{promo_codes}', codes);
        ELSE PERFORM shop.reject(400);
    END CASE;

    UPDATE public.order_change SET metadata = work, updated_at = now()
    WHERE id = parent.id AND order_id = placed.id RETURNING * INTO parent;
    placed := shop.draft_bump(placed);
    RETURN shop.draft_edit_document(placed, parent);
END;
$$;

CREATE FUNCTION shop.api_draft_add_item(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'item', 'add');
$$;

CREATE FUNCTION shop.api_draft_edit_item(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'item', 'edit');
$$;

CREATE FUNCTION shop.api_draft_remove_item(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'item', 'remove');
$$;

CREATE FUNCTION shop.api_draft_set_item(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'item', 'set');
$$;

CREATE FUNCTION shop.api_draft_add_promo(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'promo', 'add');
$$;

CREATE FUNCTION shop.api_draft_remove_promo(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'promo', 'remove');
$$;

CREATE FUNCTION shop.api_draft_add_ship(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'ship', 'add');
$$;

CREATE FUNCTION shop.api_draft_edit_ship(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'ship', 'edit');
$$;

CREATE FUNCTION shop.api_draft_remove_ship(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'ship', 'remove');
$$;

CREATE FUNCTION shop.api_draft_set_ship(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'ship', 'set');
$$;

CREATE FUNCTION shop.api_draft_drop_ship(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.draft_action(t, rid, sub_id, body, 'ship', 'drop');
$$;
