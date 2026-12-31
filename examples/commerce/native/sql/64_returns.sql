CREATE FUNCTION shop.return_document(entry public.return) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('return', jsonb_build_object(
        'id', entry.id, 'order_id', entry.order_id,
        'status', CASE WHEN entry.metadata->>'approved_at' IS NOT NULL THEN 'approved'
                       ELSE entry.status::text END,
        'reason', entry.metadata->>'reason', 'created_at', entry.created_at,
        'requested_at', entry.requested_at,
        'approved_at', entry.metadata->'approved_at'
    ));
$$;

-- The itemized reply is projected by the shared order-change workflow, which reports the change
-- rather than the filed row. The storefront contract asks for requested_at, so the echo reads it
-- back from the row this same transaction wrote before the reply reaches the shopper.
CREATE FUNCTION shop.store_return_echo(t text, reply jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT reply || jsonb_build_object('return', coalesce(reply->'return', '{}'::jsonb) ||
        jsonb_build_object('requested_at', entry.requested_at, 'created_at', entry.created_at))
    FROM public.return entry
    WHERE entry.id = reply#>>'{return,id}' AND entry.metadata->>'tenant' = t
      AND entry.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.return_create(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    order_id text := body->>'order_id';
    reason text := btrim(body->>'reason');
    placed public."order";
    saved public.return;
    line public.order_item;
    reply jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'items' THEN
        reply := shop.store_return_items(t, who, body);
        RETURN coalesce(shop.store_return_echo(t, reply), reply);
    END IF;
    IF body - ARRAY['order_id', 'reason'] <> '{}'::jsonb
        OR jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string' OR order_id = ''
        OR jsonb_typeof(body->'reason') IS DISTINCT FROM 'string' OR reason = ''
        OR octet_length(body->>'reason') > 512 OR reason COLLATE "C" ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Request and approval both serialize on the parent order.
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.metadata->>'tenant' = t AND o.metadata->>'subject' = who
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF coalesce(placed.metadata->>'fulfillment_status', placed.metadata->>'status') IS DISTINCT FROM 'delivered'
       OR placed.canceled_at IS NOT NULL THEN
        PERFORM shop.reject(409);
    END IF;
    IF EXISTS (
        SELECT FROM public.return r
        WHERE r.order_id = placed.id AND r.deleted_at IS NULL AND r.status <> 'canceled'
    ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.return (
        id, order_id, order_version, status, requested_at, created_by, metadata
    )
    VALUES (shop.uid('return_'), placed.id, placed.version, 'requested', now(), who,
            jsonb_build_object('tenant', t, 'reason', reason))
    RETURNING * INTO saved;

    -- The storefront contract requests the entire delivered order.
    FOR line IN
        SELECT i.* FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
        ORDER BY i.id
        FOR UPDATE OF i
    LOOP
        IF line.quantity <= 0 OR line.quantity > line.delivered_quantity
            OR line.return_requested_quantity <> 0 OR line.return_received_quantity <> 0
            OR line.return_dismissed_quantity <> 0 OR line.written_off_quantity <> 0 THEN
            PERFORM shop.reject(409);
        END IF;
        INSERT INTO public.return_item (id, return_id, item_id, quantity, raw_quantity, note)
        VALUES (shop.uid('retit_'), saved.id, line.item_id, line.quantity, shop.raw(line.quantity), reason);

        UPDATE public.order_item
        SET return_requested_quantity = line.quantity,
            raw_return_requested_quantity = shop.raw(line.quantity), updated_at = now()
        WHERE id = line.id;
    END LOOP;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    PERFORM shop.event(t, who, placed.id, 'return.requested');
    RETURN shop.return_document(saved);
END;
$$;

CREATE FUNCTION shop.return_approve(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    saved public.return;
BEGIN
    SELECT o.* INTO placed
    FROM public.return r
    JOIN public."order" o ON o.id = r.order_id AND o.metadata->>'tenant' = t
        AND o.deleted_at IS NULL AND NOT o.is_draft_order
    WHERE r.id = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF coalesce(placed.metadata->>'fulfillment_status', placed.metadata->>'status') IS DISTINCT FROM 'delivered'
       OR placed.canceled_at IS NOT NULL THEN
        PERFORM shop.reject(409);
    END IF;

    -- Medusa keeps a return requested through approval until goods are received.
    UPDATE public.return r
    SET metadata = r.metadata || jsonb_build_object('approved_at', now(), 'approved_by', who),
        updated_at = now()
    WHERE r.id = rid AND r.order_id = placed.id AND r.order_version = placed.version
      AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL AND r.canceled_at IS NULL
      AND r.status = 'requested' AND r.metadata->>'approved_at' IS NULL
    RETURNING r.* INTO saved;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    PERFORM shop.event(t, who, placed.id, 'return.approved');
    RETURN shop.return_document(saved);
END;
$$;

CREATE FUNCTION shop.return_list_reason(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN (
        SELECT jsonb_build_object('return_reasons',
            coalesce(jsonb_agg(to_jsonb(reason) ORDER BY reason.value, reason.id), '[]'::jsonb))
        FROM (
            SELECT r.id, r.value, r.label, r.description, r.created_at, r.updated_at
            FROM public.return_reason r
            WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
        ) reason
    );
END;
$$;

CREATE FUNCTION shop.return_get_reason(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('return_reason', jsonb_build_object(
        'id', r.id, 'value', r.value, 'label', r.label, 'description', r.description,
        'created_at', r.created_at, 'updated_at', r.updated_at
    )) INTO result
    FROM public.return_reason r
    WHERE r.id = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;
