GRANT SELECT, INSERT, DELETE ON public.order_change TO shop;
GRANT UPDATE (status, metadata, requested_by, requested_at, confirmed_by, confirmed_at,
    canceled_by, canceled_at, updated_at) ON public.order_change TO shop;
GRANT UPDATE (applied, updated_at, deleted_at) ON public.order_change_action TO shop;
GRANT UPDATE (version) ON public."order", public.order_summary TO shop;
GRANT SELECT ON public.order_shipping TO shop;
GRANT UPDATE (amount, raw_amount) ON public.payment_collection, public.payment_session TO shop;

CREATE FUNCTION shop.edit_id(t text, external_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT 'bl_edit_' || length(t)::text || ':' || t || ':' || external_id;
$$;

CREATE FUNCTION shop.edit_locked(t text, rid text) RETURNS public.order_change
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change;
    owned_order_id text;
    change_id text := shop.edit_id(t, rid);
BEGIN
    -- Every mutation of an edit or its order takes the order lock first.
    SELECT o.id INTO owned_order_id
    FROM public."order" o
    JOIN public.order_change c ON c.order_id = o.id
    WHERE c.id = change_id AND c.change_type = 'bloodline_edit' AND c.deleted_at IS NULL
      AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT c.* INTO change
    FROM public.order_change c
    WHERE c.id = change_id AND c.order_id = owned_order_id
      AND c.change_type = 'bloodline_edit' AND c.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN change;
END;
$$;

CREATE FUNCTION shop.edit_document(change public.order_change) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('edit', jsonb_build_object(
        'id', change.metadata->>'external_id', 'order_id', change.order_id,
        'status', CASE change.status WHEN 'pending' THEN 'proposed'
                      WHEN 'confirmed' THEN 'applied' WHEN 'canceled' THEN 'cancelled'
                      ELSE change.status END,
        'requested', change.metadata->>'requested', 'note', change.internal_note,
        'description', change.description,
        'version', change.metadata->'version', 'created_at', change.created_at,
        'applied_at', change.confirmed_at, 'actions', coalesce((
            SELECT jsonb_agg(a.details ORDER BY a.ordering, a.id)
            FROM public.order_change_action a
            WHERE a.order_change_id = change.id AND a.order_id = change.order_id
              AND a.deleted_at IS NULL
        ), '[]'::jsonb)
    ));
$$;

CREATE FUNCTION shop.edit_expect(change public.order_change) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    expected bigint := shop.edits_expected();
BEGIN
    IF coalesce(expected, 0) < 1 THEN PERFORM shop.reject(400); END IF;
    IF change.metadata->'version' IS DISTINCT FROM to_jsonb(expected) THEN
        PERFORM shop.reject(412);
    END IF;
END;
$$;

CREATE FUNCTION shop.api_get_order_edits(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    filters jsonb := body - ARRAY['limit', 'offset'];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR filters - ARRAY['id', 'order_id', 'status', 'q'] <> '{}'
       OR (body ? 'limit' AND coalesce(body->>'limit', '') !~ '^[0-9]{1,3}$')
       OR (body ? 'offset' AND coalesce(body->>'offset', '') !~ '^[0-9]{1,5}$') THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce((body->>'limit')::integer, 20);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;

    RETURN (
        WITH visible AS MATERIALIZED (
            SELECT c.id, c.created_at
            FROM public.order_change c
            JOIN public."order" o ON o.id = c.order_id
            WHERE c.change_type = 'bloodline_edit' AND c.deleted_at IS NULL
              AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
              AND (NOT filters ? 'id' OR c.metadata->>'external_id' = filters->>'id'
                   OR filters->'id' ? (c.metadata->>'external_id'))
              AND (NOT filters ? 'order_id' OR c.order_id = filters->>'order_id'
                   OR filters->'order_id' ? c.order_id)
              AND (NOT filters ? 'status' OR filters->>'status' = CASE c.status
                   WHEN 'pending' THEN 'proposed' WHEN 'confirmed' THEN 'applied'
                   WHEN 'canceled' THEN 'cancelled' ELSE c.status END)
              AND (NOT filters ? 'q' OR strpos(lower(concat_ws(' ', c.metadata->>'external_id', c.order_id,
                   c.internal_note, c.description)), lower(filters->>'q')) > 0)
        ), page AS (
            SELECT coalesce(jsonb_agg(shop.edit_document(c)->'edit' ORDER BY c.created_at DESC, c.id),
                '[]'::jsonb) AS rows
            FROM (SELECT v.id FROM visible v ORDER BY v.created_at DESC, v.id
                LIMIT page_limit OFFSET page_offset) p
            JOIN public.order_change c ON c.id = p.id
        )
        SELECT jsonb_build_object('edits', rows, 'order_edits', rows,
            'count', (SELECT count(*) FROM visible), 'limit', page_limit, 'offset', page_offset) FROM page
    );
END;
$$;

CREATE FUNCTION shop.api_get_order_edits_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT shop.edit_document(c) INTO result
    FROM public.order_change c
    JOIN public."order" o ON o.id = c.order_id
    WHERE c.id = shop.edit_id(t, rid) AND c.change_type = 'bloodline_edit' AND c.deleted_at IS NULL
      AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_post_order_edits(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    change public.order_change;
    external_id text := body->>'id';
    order_id text := body->>'order_id';
    requested text := body->>'requested';
    note text := body->>'note';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['id', 'order_id', 'requested', 'note', 'description'] <> '{}'::jsonb
       OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'requested') IS DISTINCT FROM 'string'
       OR (body ? 'note' AND jsonb_typeof(body->'note') IS DISTINCT FROM 'string')
       OR (body ? 'description' AND jsonb_typeof(body->'description') IS DISTINCT FROM 'string')
       OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       OR order_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       OR requested NOT IN ('placed', 'shipped', 'delivered', 'cancelled')
       OR octet_length(note) > 512 OR octet_length(body->>'description') > 512 THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    -- Medusa keeps at most one open edit per order; confirmed edits stay addressable.
    IF EXISTS (
        SELECT FROM public.order_change c
        WHERE c.order_id = placed.id AND c.change_type = 'bloodline_edit'
          AND c.status IN ('pending', 'requested') AND c.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.order_change AS c (id, order_id, version, change_type, internal_note, description,
        created_by, metadata)
    VALUES (shop.edit_id(t, external_id), placed.id, placed.version, 'bloodline_edit', note,
        body->>'description', who,
        jsonb_build_object('external_id', external_id, 'version', 1, 'requested', requested))
    ON CONFLICT DO NOTHING RETURNING c.* INTO change;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN shop.edit_document(change);
END;
$$;

CREATE FUNCTION shop.api_delete_order_edits_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change := shop.edit_locked(t, rid);
BEGIN
    IF change.status <> 'pending' THEN PERFORM shop.reject(404); END IF;
    DELETE FROM public.order_change c WHERE c.id = change.id;
    RETURN jsonb_build_object('edit', jsonb_build_object('id', rid, 'object', 'order-edit', 'deleted', true));
END;
$$;
CREATE FUNCTION shop.api_get_order_changes(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('order_changes', shop.events(t, who, rid, body)->'events');
$$;

CREATE FUNCTION shop.api_get_order_changes_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('order_id', rid, 'changes', coalesce(
        jsonb_agg(to_jsonb(event) ORDER BY event.seq DESC), '[]'::jsonb))
    FROM (
        SELECT (n.data->>'seq')::bigint AS seq, n.trigger_type AS kind, n.created_at
        FROM public.notification n
        WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.resource_type = 'order'
          AND n.resource_id = rid AND n.deleted_at IS NULL
        ORDER BY seq DESC LIMIT 100
    ) event;
$$;

CREATE FUNCTION shop.edit_turn(t text, who text, rid text, body jsonb, previous text, next_status text)
RETURNS public.order_change LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change;
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb OR shop.edits_body_present() THEN
        PERFORM shop.reject(400);
    END IF;
    IF coalesce(shop.edits_expected(), 0) < 1 THEN PERFORM shop.reject(400); END IF;
    change := shop.edit_locked(t, rid);
    PERFORM shop.edit_expect(change);
    IF change.status <> previous THEN PERFORM shop.reject(409); END IF;

    UPDATE public.order_change c SET status = next_status,
        metadata = change.metadata || jsonb_build_object('version', (change.metadata->>'version')::bigint + 1),
        requested_by = CASE WHEN next_status = 'requested' THEN who ELSE c.requested_by END,
        requested_at = CASE WHEN next_status = 'requested' THEN now() ELSE c.requested_at END,
        confirmed_by = CASE WHEN next_status = 'confirmed' THEN who ELSE c.confirmed_by END,
        confirmed_at = CASE WHEN next_status = 'confirmed' THEN now() ELSE c.confirmed_at END,
        canceled_by = CASE WHEN next_status = 'canceled' THEN who ELSE c.canceled_by END,
        canceled_at = CASE WHEN next_status = 'canceled' THEN now() ELSE c.canceled_at END,
        updated_at = now()
    WHERE c.id = change.id RETURNING c.* INTO change;
    RETURN change;
END;
$$;

CREATE FUNCTION shop.api_order_actions_request(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change := shop.edit_turn(t, who, rid, body, 'pending', 'requested');
BEGIN
    RETURN shop.edit_document(change);
END;
$$;

CREATE FUNCTION shop.api_order_changes_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change := shop.edit_turn(t, who, rid, body, 'requested', 'canceled');
BEGIN
    UPDATE public.order_change_action a SET deleted_at = now(), updated_at = now()
    WHERE a.order_change_id = change.id AND a.order_id = change.order_id AND a.deleted_at IS NULL;
    RETURN shop.edit_document(change);
END;
$$;

CREATE FUNCTION shop.edit_set_status(t text, who text, placed public."order", requested text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    previous text := placed.metadata->>'status';
BEGIN
    IF previous = requested THEN RETURN; END IF;
    IF requested = 'cancelled' THEN
        PERFORM shop.fulfill(t, who, placed.id, '{"status":"cancelled"}');
        RETURN;
    END IF;
    IF ((previous = 'placed' AND requested IN ('shipped', 'delivered'))
        OR (previous = 'shipped' AND requested = 'delivered')) IS NOT TRUE THEN
        PERFORM shop.reject(409);
    END IF;
    IF previous = 'placed' THEN PERFORM shop.ship(placed.id, 'shipped'); END IF;
    IF requested = 'delivered' THEN PERFORM shop.ship(placed.id, 'delivered'); END IF;

    UPDATE public."order" o SET
        status = (CASE requested WHEN 'delivered' THEN 'completed' ELSE 'pending' END)::public.order_status_enum,
        metadata = o.metadata || jsonb_build_object('status', requested), updated_at = now()
    WHERE o.id = placed.id AND o.metadata->>'tenant' = t;
END;
$$;

CREATE FUNCTION shop.api_post_order_edits_one_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change := shop.edit_locked(t, rid);
    placed public."order";
BEGIN
    IF change.status <> 'pending' OR EXISTS (
        SELECT FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.order_id = change.order_id AND a.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    SELECT o.* INTO STRICT placed FROM public."order" o WHERE o.id = change.order_id;
    IF change.version <> placed.version THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.edit_set_status(t, who, placed, change.metadata->>'requested');

    UPDATE public.order_change c SET status = 'confirmed', confirmed_by = who,
        confirmed_at = now(), updated_at = now()
    WHERE c.id = change.id RETURNING c.* INTO change;
    RETURN shop.edit_document(change);
END;
$$;

CREATE FUNCTION shop.edit_reprice_payment(t text, placed public."order", next_total numeric)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collection public.payment_collection;
    repriced numeric := trim_scale(next_total / 100);
BEGIN
    FOR collection IN
        SELECT pc.* FROM public.order_payment_collection link
        JOIN public.payment_collection pc ON pc.id = link.payment_collection_id AND pc.deleted_at IS NULL
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
        ORDER BY pc.id FOR UPDATE OF pc
    LOOP
        IF collection.metadata->>'tenant' IS DISTINCT FROM t
           OR collection.currency_code IS DISTINCT FROM placed.currency_code
           OR collection.metadata->>'cart_id' IS DISTINCT FROM placed.id
           OR collection.metadata->>'subject' IS DISTINCT FROM
                coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject')
           OR collection.metadata->'version' IS DISTINCT FROM placed.metadata->'version'
           OR collection.status NOT IN ('not_paid', 'awaiting')
           OR collection.authorized_amount IS NOT NULL
           OR EXISTS (
               SELECT FROM public.payment_session s
               WHERE s.payment_collection_id = collection.id AND s.deleted_at IS NULL
                 AND (s.provider_id <> 'pp_system_default' OR s.status <> 'pending'
                      OR s.currency_code IS DISTINCT FROM placed.currency_code)
           ) THEN PERFORM shop.reject(409); END IF;

        UPDATE public.payment_collection pc
        SET amount = repriced, raw_amount = shop.raw(repriced), updated_at = now()
        WHERE pc.id = collection.id;
        UPDATE public.payment_session s
        SET amount = repriced, raw_amount = shop.raw(repriced), updated_at = now()
        WHERE s.payment_collection_id = collection.id AND s.deleted_at IS NULL;
    END LOOP;
END;
$$;

CREATE FUNCTION shop.edit_write_order(t text, placed public."order", change public.order_change)
RETURNS public."order" LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    old_version integer := placed.version;
    next_version integer := old_version + 1;
    line public.order_line_item;
    item public.order_item;
    shipping public.order_shipping_method;
    ship_action public.order_change_action;
    input record;
    quote jsonb := placed.metadata->'quote';
    sources jsonb := '{}'::jsonb;
    amounts jsonb;
    applied jsonb;
    line_discounts jsonb;
    taxes jsonb;
    subtotal numeric;
    discount numeric;
    shipping_minor numeric := (placed.metadata#>>'{quote,shipping}')::numeric;
    shipping_discount numeric;
    keep_shipping_discount boolean := true;
    tax numeric;
    next_total numeric;
    line_count bigint;
BEGIN
    IF placed.metadata->>'status' IS DISTINCT FROM 'placed' OR placed.status = 'canceled'
       OR shop.order_payment(placed) IS DISTINCT FROM 'pending' OR quote->>'discount' IS NULL
       OR shipping_minor IS NULL THEN PERFORM shop.reject(409); END IF;

    -- Mixed merchandise and freight offers can depend on the same delivery
    -- eligibility. Keep that redeemed combination outside the edit path.
    shipping_discount := coalesce((placed.metadata->>'pricing_shipping_discount')::numeric, 0);
    IF shipping_discount > 0 AND (quote->>'discount')::numeric > shipping_discount THEN
        PERFORM shop.reject(409);
    END IF;

    -- Replacing order lines would invalidate active item-level fulfillment links.
    IF EXISTS (
        SELECT FROM public.order_fulfillment link
        JOIN public.fulfillment f ON f.id = link.fulfillment_id
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
          AND f.canceled_at IS NULL AND f.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    -- Older draft conversions and edits could leave the current version without a matching allocation.
    IF (placed.metadata @> '{"draft_converted":true}' AND NOT (placed.metadata ? 'checkout_inventory'))
       OR EXISTS (
           SELECT FROM shop.order_stock(placed) s
           WHERE NOT EXISTS (
               SELECT FROM public.order_item i
               WHERE i.order_id = placed.id AND i.version = old_version AND i.deleted_at IS NULL
                 AND i.item_id = s.line_id
           )
       ) THEN PERFORM shop.reject(409); END IF;

    -- First construct the next version under the order lock. Any refusal rolls
    -- back these rows along with stock, payment, and change mutations.
    FOR input IN
        WITH actions AS (
            SELECT a.* FROM public.order_change_action a
            WHERE a.order_change_id = change.id AND a.order_id = placed.id AND a.deleted_at IS NULL
              AND a.action IN ('ITEM_ADD', 'ITEM_UPDATE')
        )
        SELECT i.id AS existing_id, i.item_id AS line_id, a.details, NULL::text AS variant_id
        FROM public.order_item i
        LEFT JOIN LATERAL (
            SELECT a.details FROM actions a WHERE a.action = 'ITEM_UPDATE' AND a.reference_id = i.item_id
            ORDER BY a.ordering DESC, a.id DESC LIMIT 1
        ) a ON true
        WHERE i.order_id = placed.id AND i.version = old_version AND i.deleted_at IS NULL
        UNION ALL
        SELECT NULL, NULL, a.details, a.reference_id FROM actions a WHERE a.action = 'ITEM_ADD'
    LOOP
        IF input.details->>'removed' = 'true' THEN CONTINUE; END IF;
        IF input.existing_id IS NOT NULL THEN
            SELECT i.* INTO STRICT item FROM public.order_item i WHERE i.id = input.existing_id;
            SELECT l.* INTO STRICT line FROM public.order_line_item l WHERE l.id = input.line_id AND l.deleted_at IS NULL;
        ELSE
            item := NULL;
            line := NULL;
            SELECT p.id, p.title, v.id, v.title, v.sku, v.barcode
            INTO line.product_id, line.title, line.variant_id, line.variant_title, line.variant_sku, line.variant_barcode
            FROM public.product_variant v
            JOIN public.product p ON p.id = v.product_id AND p.deleted_at IS NULL
            WHERE v.id = input.variant_id AND v.deleted_at IS NULL
              AND p.metadata->>'tenant' = t AND p.status = 'published';
            IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
            line.product_title := line.title;
            line.requires_shipping := true;
            line.is_discountable := true;
            line.is_tax_inclusive := false;
            line.is_giftcard := false;
            line.is_custom_price := false;
            item.fulfilled_quantity := 0;
            item.raw_fulfilled_quantity := shop.raw(0);
            item.shipped_quantity := 0;
            item.raw_shipped_quantity := shop.raw(0);
            item.delivered_quantity := 0;
            item.raw_delivered_quantity := shop.raw(0);
            item.return_requested_quantity := 0;
            item.raw_return_requested_quantity := shop.raw(0);
            item.return_received_quantity := 0;
            item.raw_return_received_quantity := shop.raw(0);
            item.return_dismissed_quantity := 0;
            item.raw_return_dismissed_quantity := shop.raw(0);
            item.written_off_quantity := 0;
            item.raw_written_off_quantity := shop.raw(0);
        END IF;
        line.id := shop.uid('ordli_');
        line.totals_id := NULL;
        line.unit_price := coalesce((input.details->>'unit_price')::numeric / 100, item.unit_price, line.unit_price);
        line.raw_unit_price := shop.raw(line.unit_price);
        line.created_at := now();
        line.updated_at := now();

        item.id := shop.uid('orditem_');
        item.order_id := placed.id;
        item.version := next_version;
        item.item_id := line.id;
        item.quantity := coalesce((input.details->>'quantity')::numeric, item.quantity);
        item.raw_quantity := shop.raw(item.quantity);
        item.unit_price := line.unit_price;
        item.raw_unit_price := line.raw_unit_price;
        item.created_at := now();
        item.updated_at := now();
        IF item.quantity IS NULL OR item.quantity NOT BETWEEN 1 AND 99
           OR line.unit_price IS NULL OR line.unit_price NOT BETWEEN 0 AND 9999999.99
        THEN PERFORM shop.reject(409); END IF;

        INSERT INTO public.order_line_item SELECT (line).*;
        INSERT INTO public.order_item SELECT (item).*;
        UPDATE public.order_line_item l SET totals_id = item.id WHERE l.id = line.id;
        IF input.line_id IS NOT NULL THEN
            sources := sources || jsonb_build_object(line.id, input.line_id);
        END IF;
    END LOOP;

    SELECT count(*), sum(i.unit_price * i.quantity * 100),
        jsonb_agg(jsonb_build_object('id', l.id, 'product_id', l.product_id, 'gross', i.unit_price * i.quantity * 100))
    INTO line_count, subtotal, amounts
    FROM public.order_item i
    JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
    WHERE i.order_id = placed.id AND i.version = next_version AND i.deleted_at IS NULL;
    IF line_count NOT BETWEEN 1 AND 20 THEN PERFORM shop.reject(409); END IF;

    placed.metadata := placed.metadata || jsonb_build_object('checkout_inventory',
        shop.allocate_stock(t, placed.sales_channel_id,
            shop.order_stock_demand(t, placed.id, next_version), placed));

    SELECT a.* INTO ship_action FROM public.order_change_action a
    WHERE a.order_change_id = change.id AND a.order_id = placed.id AND a.deleted_at IS NULL
      AND a.action = 'SHIPPING_ADD'
    ORDER BY a.ordering DESC, a.id DESC LIMIT 1;
    IF FOUND THEN
        SELECT s.name, s.id INTO shipping.name, shipping.shipping_option_id
        FROM public.shipping_option s
        WHERE s.id = ship_action.reference_id AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

        SELECT EXISTS (
            SELECT FROM public.order_shipping s
            JOIN public.order_shipping_method method ON method.id = s.shipping_method_id AND method.deleted_at IS NULL
            WHERE s.order_id = placed.id AND s.version = old_version AND s.deleted_at IS NULL
              AND s.return_id IS NULL AND s.claim_id IS NULL AND s.exchange_id IS NULL
              AND method.shipping_option_id = shipping.shipping_option_id
        ) INTO keep_shipping_discount;

        shipping.id := ship_action.details->>'method_id';
        shipping_minor := (ship_action.details->>'amount')::numeric;
        shipping.amount := trim_scale(shipping_minor / 100);
        shipping.raw_amount := shop.raw(shipping.amount);
        INSERT INTO public.order_shipping_method (id, name, amount, raw_amount, shipping_option_id)
        VALUES (shipping.id, shipping.name, shipping.amount, shipping.raw_amount, shipping.shipping_option_id);
        INSERT INTO public.order_shipping (id, order_id, version, shipping_method_id)
        VALUES (shop.uid('os_'), placed.id, next_version, shipping.id);
        quote := quote || jsonb_build_object('delivery', ship_action.details->>'shipping_option_id',
            'delivery_name', shipping.name);
    ELSE
        INSERT INTO public.order_shipping (id, order_id, version, shipping_method_id)
        SELECT shop.uid('os_'), s.order_id, next_version, s.shipping_method_id
        FROM public.order_shipping s
        WHERE s.order_id = placed.id AND s.version = old_version AND s.deleted_at IS NULL
          AND s.return_id IS NULL AND s.claim_id IS NULL AND s.exchange_id IS NULL;
    END IF;

    applied := shop.edit_discounts(placed, amounts, sources, CASE WHEN keep_shipping_discount THEN shipping_minor ELSE 0 END);
    discount := (applied->>'discount')::numeric;
    shipping_discount := (applied->>'shipping_discount')::numeric;
    line_discounts := applied->'line_discounts';
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('pricing:tax:' || t, 0));
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('pricing:preference:' || t, 0));
    taxes := shop.edit_tax(placed, amounts, subtotal, discount - shipping_discount, line_discounts);
    tax := (taxes->>'total')::numeric;
    next_total := subtotal - discount + tax + shipping_minor;
    IF next_total IS DISTINCT FROM (quote->>'total')::numeric THEN
        PERFORM shop.edit_reprice_payment(t, placed, next_total);
    END IF;

    FOR input IN SELECT * FROM jsonb_to_recordset(amounts) AS priced(id text, gross numeric) LOOP
        UPDATE public.order_line_item l SET is_tax_inclusive = (taxes->>'inclusive')::boolean
        WHERE l.id = input.id;
        PERFORM shop.write_order_line_charges(input.id, next_version, input.gross / 100,
            coalesce((line_discounts->>input.id)::numeric, 0) / 100, taxes->'lines'->input.id,
            applied->'offers', input.id, applied->>'code');
    END LOOP;
    IF shipping_discount > 0 AND shipping.id IS NULL THEN
        SELECT s.shipping_method_id INTO STRICT shipping.id FROM public.order_shipping s
        WHERE s.order_id = placed.id AND s.version = next_version AND s.deleted_at IS NULL
          AND s.return_id IS NULL AND s.claim_id IS NULL AND s.exchange_id IS NULL;
    END IF;
    PERFORM shop.write_order_shipping_discount(shipping.id, next_version, shipping_discount / 100,
        applied->'offers', applied->>'code');

    IF applied ? 'offers' THEN
        SELECT quote || jsonb_build_object('promotions', coalesce(jsonb_agg(
            jsonb_build_object('code', offer->'code', 'discount', trim_scale((offer->>'discount')::numeric),
                'shipping_discount', trim_scale((offer->>'shipping_discount')::numeric)) ORDER BY position), '[]'::jsonb))
        INTO quote FROM jsonb_array_elements(applied->'offers') WITH ORDINALITY AS entry(offer, position);
    END IF;
    quote := quote || jsonb_build_object(
        'subtotal', trim_scale(subtotal), 'discount', trim_scale(discount), 'tax', trim_scale(tax),
        'shipping', trim_scale(shipping_minor), 'total', trim_scale(next_total), 'currency', placed.currency_code);
    placed.metadata := placed.metadata || jsonb_build_object('quote', quote,
        'pricing_applied', applied, 'pricing_line_discounts', line_discounts,
        'pricing_shipping_discount', shipping_discount, 'pricing_line_taxes', taxes->'lines');
    placed.version := next_version;
    UPDATE public."order" o SET metadata = placed.metadata, version = next_version, updated_at = now()
    WHERE o.id = placed.id;
    UPDATE public.order_summary s SET version = next_version
    WHERE s.id = 'ordsum_' || placed.id AND s.order_id = placed.id AND s.version = old_version AND s.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.refresh_order_summary(placed.id);

    RETURN placed;
END;
$$;

CREATE FUNCTION shop.api_order_actions_apply(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change := shop.edit_turn(t, who, rid, body, 'requested', 'confirmed');
    placed public."order";
    requested text := change.metadata->>'requested';
BEGIN
    SELECT o.* INTO STRICT placed FROM public."order" o WHERE o.id = change.order_id;
    IF change.version <> placed.version OR placed.metadata->>'status' IS DISTINCT FROM 'placed'
       OR shop.order_payment(placed) IS DISTINCT FROM 'pending' OR requested = 'cancelled' THEN
        PERFORM shop.reject(409);
    END IF;
    IF EXISTS (
        SELECT FROM public.order_change_action a
        WHERE a.order_change_id = change.id AND a.order_id = change.order_id AND a.deleted_at IS NULL
    ) THEN
        placed := shop.edit_write_order(t, placed, change);
        UPDATE public.order_change_action a SET applied = true, updated_at = now()
        WHERE a.order_change_id = change.id AND a.order_id = change.order_id AND a.deleted_at IS NULL;
    END IF;
    PERFORM shop.edit_set_status(t, who, placed, requested);
    PERFORM shop.event(t, who, placed.id, 'order.edit.applied');
    RETURN shop.edit_document(change);
END;
$$;
