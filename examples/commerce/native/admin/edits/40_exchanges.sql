CREATE FUNCTION shop.exchange_summary(entry public.order_exchange, change public.order_change)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', entry.id, 'order_id', entry.order_id, 'created_at', entry.created_at,
        'status', CASE change.status WHEN 'pending' THEN 'draft' WHEN 'declined' THEN 'withdrawn'
                                    WHEN 'canceled' THEN 'cancelled' ELSE change.status END,
        'version', coalesce((change.metadata->>'shop_version')::bigint, 1),
        'product_id', entry.metadata->'product_id', 'replacement', entry.metadata->'replacement',
        'quantity', entry.metadata->'quantity', 'note', entry.metadata->'note');
$$;

CREATE FUNCTION shop.exchange_document(t text, rid text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'exchange', shop.exchange_summary(e, c) || jsonb_build_object('actions', actions.items),
        'order_preview', jsonb_build_object('id', o.id, 'currency_code', o.currency_code,
            'items', shop.order_document(o, false)->'items', 'actions', actions.items)
    ) INTO result
    FROM public.order_exchange e
    JOIN public."order" o ON o.id = e.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
        AND o.metadata->>'tenant' = t
    JOIN LATERAL (
        SELECT change.* FROM public.order_change change
        WHERE change.exchange_id = e.id AND change.order_id = o.id AND change.deleted_at IS NULL
        ORDER BY change.created_at DESC, change.id DESC LIMIT 1
    ) c ON true
    CROSS JOIN LATERAL (
        SELECT coalesce(jsonb_agg(a.details ORDER BY a.ordering, a.id), '[]'::jsonb) AS items
        FROM public.order_change_action a
        WHERE a.order_change_id = c.id AND a.order_id = o.id AND a.exchange_id = e.id
            AND a.deleted_at IS NULL
    ) actions
    WHERE e.id = rid AND e.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

-- Exchange writes take the same order lock before touching the exchange or any of its actions.
CREATE FUNCTION shop.exchange_lock(t text, rid text) RETURNS public.order_change
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed_id text;
    locked public.order_change;
BEGIN
    SELECT o.id INTO placed_id
    FROM public.order_exchange e
    JOIN public."order" o ON o.id = e.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
        AND o.metadata->>'tenant' = t
    WHERE e.id = rid AND e.deleted_at IS NULL
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    PERFORM FROM public.order_exchange e
    WHERE e.id = rid AND e.order_id = placed_id AND e.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT c.* INTO locked FROM public.order_change c
    WHERE c.order_id = placed_id AND c.exchange_id = rid AND c.deleted_at IS NULL
    ORDER BY c.created_at DESC, c.id DESC LIMIT 1 FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN locked;
END;
$$;

CREATE FUNCTION shop.exchange_expected(locked public.order_change) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE expected bigint := shop.edits_expected();
BEGIN
    IF expected < 1 THEN PERFORM shop.reject(400); END IF;
    IF expected <> coalesce((locked.metadata->>'shop_version')::bigint, 1)
    THEN PERFORM shop.reject(412); END IF;
END;
$$;

CREATE FUNCTION shop.exchange_bump(locked public.order_change) RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    UPDATE public.order_change
    SET metadata = coalesce(metadata, '{}'::jsonb) ||
            jsonb_build_object('shop_version', coalesce((locked.metadata->>'shop_version')::bigint, 1) + 1),
        updated_at = now()
    WHERE id = locked.id;
$$;

CREATE FUNCTION shop.api_exchanges_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('exchanges', coalesce(
        jsonb_agg(entries.summary ORDER BY entries.created_at DESC, entries.id DESC), '[]'::jsonb))
    FROM (
        SELECT e.id, e.created_at, shop.exchange_summary(e, c) AS summary
        FROM public.order_exchange e
        JOIN public."order" o ON o.id = e.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
            AND o.metadata->>'tenant' = t
        JOIN LATERAL (
            SELECT change.* FROM public.order_change change
            WHERE change.exchange_id = e.id AND change.order_id = o.id AND change.deleted_at IS NULL
            ORDER BY change.created_at DESC, change.id DESC LIMIT 1
        ) c ON true
        WHERE e.deleted_at IS NULL
        ORDER BY e.created_at DESC, e.id DESC LIMIT 100
    ) entries;
$$;

CREATE FUNCTION shop.api_exchanges_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.exchange_document(t, rid);
$$;

CREATE FUNCTION shop.api_exchanges_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    order_key text := body->>'order_id';
    product_key text := body->>'product_id';
    replacement_key text := body->>'replacement';
    note text := body->>'note';
    count_text text := body->>'quantity';
    units integer;
    exchange_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['order_id', 'product_id', 'replacement', 'quantity', 'note'] <> '{}'::jsonb
        OR jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string'
        OR order_key COLLATE "C" !~ '^cart_[0-9a-f]{32}$'
        OR jsonb_typeof(body->'product_id') IS DISTINCT FROM 'string'
        OR product_key !~ '[^[:space:]]' OR octet_length(product_key) > 64
        OR jsonb_typeof(body->'replacement') IS DISTINCT FROM 'string'
        OR replacement_key !~ '[^[:space:]]' OR octet_length(replacement_key) > 64
        OR product_key = replacement_key
        OR jsonb_typeof(body->'quantity') IS DISTINCT FROM 'number'
        OR count_text COLLATE "C" !~ '^[1-9][0-9]?$'
        OR jsonb_typeof(body->'note') IS DISTINCT FROM 'string'
        OR note !~ '[^[:space:]]' OR octet_length(note) > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
    units := count_text::integer;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_key AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF NOT EXISTS (
        SELECT FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
            AND p.metadata->>'external_id' = product_key AND i.quantity >= units
    ) OR NOT EXISTS (
        SELECT FROM public.product p WHERE p.id = shop.pid(t, replacement_key)
            AND p.metadata->>'tenant' = t AND p.metadata->>'external_id' = replacement_key
            AND p.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    exchange_id := shop.uid('exchange_');
    INSERT INTO public.order_exchange (id, order_id, order_version, created_by, metadata)
    VALUES (exchange_id, placed.id, placed.version, who,
            jsonb_build_object('product_id', product_key, 'replacement', replacement_key, 'quantity', units, 'note', note));

    INSERT INTO public.order_change (id, order_id, version, change_type, exchange_id, created_by, internal_note)
    VALUES (shop.uid('ordch_'), placed.id, placed.version, 'exchange', exchange_id, who, note);
    RETURN shop.exchange_document(t, exchange_id);
END;
$$;

CREATE FUNCTION shop.exchange_transition(t text, who text, rid text, prior text, target text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE locked public.order_change := shop.exchange_lock(t, rid);
BEGIN
    PERFORM shop.exchange_expected(locked);
    IF locked.status <> prior THEN PERFORM shop.reject(409); END IF;

    UPDATE public.order_change
    SET status = target,
        requested_by = CASE WHEN target = 'requested' THEN who ELSE requested_by END,
        requested_at = CASE WHEN target = 'requested' THEN now() ELSE requested_at END,
        declined_by = CASE WHEN target = 'declined' THEN who ELSE declined_by END,
        declined_at = CASE WHEN target = 'declined' THEN now() ELSE declined_at END,
        canceled_by = CASE WHEN target = 'canceled' THEN who ELSE canceled_by END,
        canceled_at = CASE WHEN target = 'canceled' THEN now() ELSE canceled_at END
    WHERE id = locked.id;
    PERFORM shop.exchange_bump(locked);

    UPDATE public.order_exchange
    SET updated_at = now(), canceled_at = CASE WHEN target = 'canceled' THEN now() ELSE canceled_at END
    WHERE id = rid AND order_id = locked.order_id;
    RETURN shop.exchange_document(t, rid);
END;
$$;

CREATE FUNCTION shop.api_exchange_request(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.exchange_transition(t, who, rid, 'pending', 'requested');
$$;

CREATE FUNCTION shop.api_exchange_withdraw(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.exchange_transition(t, who, rid, 'pending', 'declined');
$$;

CREATE FUNCTION shop.api_exchange_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.exchange_transition(t, who, rid, 'requested', 'canceled');
$$;

GRANT SELECT, INSERT ON public.order_exchange, public.order_change TO shop;
GRANT UPDATE (updated_at, canceled_at) ON public.order_exchange TO shop;
GRANT UPDATE (status, requested_by, requested_at, declined_by, declined_at, canceled_by,
    canceled_at, metadata, updated_at) ON public.order_change TO shop;
GRANT USAGE ON SEQUENCE public.order_exchange_display_id_seq TO shop;
