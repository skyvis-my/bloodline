GRANT UPDATE (email, locale, shipping_address_id, billing_address_id) ON public."order" TO shop;
GRANT SELECT, INSERT ON public.order_address TO shop;
GRANT SELECT (order_id, fulfillment_id, deleted_at) ON public.order_fulfillment TO shop;
GRANT INSERT (id, order_id, version, status, change_type, created_by, confirmed_by, confirmed_at)
    ON public.order_change TO shop;
GRANT INSERT (id, order_id, version, order_change_id, reference, reference_id, action, details, applied)
    ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;

CREATE FUNCTION shop.orders_ops_lock(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END;
$$;

-- An order address is one entity, so every member stays on the wire even when the destination
-- omitted it. The admin override repeats the same members after an order operation writes a record.
CREATE FUNCTION shop.orders_ops_address(address_id text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(a.metadata->'admin_address', jsonb_build_object(
        'id', a.id, 'customer_id', a.customer_id,
        'company', a.company, 'first_name', a.first_name, 'last_name', a.last_name,
        'address_1', a.address_1, 'address_2', a.address_2, 'city', a.city,
        'country_code', a.country_code, 'province', a.province, 'postal_code', a.postal_code,
        'phone', a.phone, 'metadata', a.metadata))
    FROM public.order_address a WHERE a.id = address_id AND a.deleted_at IS NULL;
$$;

-- The operation reply reads the summary of the version it just wrote; a caller that quotes the wire
-- amounts converts it, the checkout-shaped previews keep the stored major units.
CREATE FUNCTION shop.orders_ops_summary(placed public."order") RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT s.totals FROM public.order_summary s
    WHERE s.order_id = placed.id AND s.version = placed.version AND s.deleted_at IS NULL
    ORDER BY s.id LIMIT 1;
$$;

CREATE FUNCTION shop.orders_ops_view(placed public."order") RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.order_document(placed, true) || jsonb_build_object(
        'id', placed.id,
        'fulfillment_status', coalesce(placed.metadata->'fulfillment_status', placed.metadata->'status'),
        'email', placed.email, 'locale', placed.locale,
        'shipping_address', shop.orders_ops_address(placed.shipping_address_id),
        'billing_address', shop.orders_ops_address(placed.billing_address_id),
        'metadata', coalesce(placed.metadata->'admin_metadata', '{}'::jsonb),
        'archived_at', placed.metadata->'archived_at', 'completed_at', placed.metadata->'completed_at',
        'canceled_at', placed.canceled_at, 'updated_at', placed.updated_at,
        'summary', shop.orders_ops_summary(placed),
        'credit_lines', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', c.id, 'amount', trim_scale(c.amount * 100),
                'reference', c.reference, 'reference_id', c.reference_id,
                'metadata', coalesce(c.metadata, '{}'::jsonb), 'created_at', c.created_at)
                ORDER BY c.created_at, c.id)
            FROM public.order_credit_line c WHERE c.order_id = placed.id AND c.deleted_at IS NULL
        ), '[]'::jsonb));
$$;

CREATE FUNCTION shop.orders_ops_object(value jsonb, max_bytes integer) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(value) = 'object' THEN
        octet_length(value::text) <= max_bytes AND (SELECT count(*) FROM jsonb_object_keys(value)) <= 256
    ELSE false END;
$$;

-- A patch carries the members an operator chose, so the rest of the destination carries over from
-- the record it replaces. Checkout aliases stay readable because they never name a stored column.
CREATE FUNCTION shop.orders_ops_merge(prior jsonb, address jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'company', coalesce(address->>'company', prior->>'company'),
        'first_name', coalesce(address->>'first_name', prior->>'first_name'),
        'last_name', coalesce(address->>'last_name', prior->>'last_name'),
        'address_1', coalesce(address->>'address_1', address->>'address', prior->>'address_1'),
        'address_2', coalesce(address->>'address_2', prior->>'address_2'),
        'city', coalesce(address->>'city', prior->>'city'),
        'country_code', coalesce(lower(address->>'country_code'), lower(address->>'country'),
            prior->>'country_code'),
        'province', coalesce(address->>'province', prior->>'province'),
        'postal_code', coalesce(address->>'postal_code', prior->>'postal_code'),
        'phone', coalesce(address->>'phone', prior->>'phone'),
        'metadata', CASE WHEN jsonb_typeof(address->'metadata') = 'object' THEN address->'metadata'
            WHEN jsonb_typeof(prior->'metadata') = 'object' THEN (prior->'metadata')::jsonb - 'admin_address'
            ELSE '{}'::jsonb END);
$$;

-- The quote priced the destination's country, so an operation moves an order within it and never to
-- another one. A record that does not name a country leaves the stored one in place. The comparison
-- normalizes both sides because the write below lowercases the member, so a request that re-states
-- the stored country in another case cannot be mistaken for a move.
CREATE FUNCTION shop.orders_ops_country(address jsonb, prior jsonb) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    asked text := lower(coalesce(address->>'country_code', address->>'country'));
BEGIN
    IF prior IS NOT NULL AND asked IS NOT NULL
       AND asked IS DISTINCT FROM lower(prior->>'country_code') THEN
        PERFORM shop.refuse('invalid_data', 'Country code cannot be changed');
    END IF;
END;
$$;

CREATE FUNCTION shop.orders_ops_write_address(placed public."order", prior jsonb, address jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    handle text := shop.uid('ordaddr_');
    merged jsonb := shop.orders_ops_merge(prior, address);
    written jsonb;
BEGIN
    written := jsonb_build_object('id', handle, 'customer_id', placed.customer_id) || merged ||
        (address - ARRAY['id', 'customer_id', 'company', 'first_name', 'last_name', 'address_1',
            'address_2', 'city', 'country_code', 'province', 'postal_code', 'phone', 'metadata',
            'admin_address']);
    INSERT INTO public.order_address (
        id, customer_id, company, first_name, last_name, address_1, address_2, city,
        country_code, province, postal_code, phone, metadata
    ) VALUES (
        handle, placed.customer_id, merged->>'company', merged->>'first_name', merged->>'last_name',
        merged->>'address_1', merged->>'address_2', merged->>'city', merged->>'country_code',
        merged->>'province', merged->>'postal_code', merged->>'phone',
        merged->'metadata' || jsonb_build_object('admin_address', written)
    );
    RETURN written;
END;
$$;

-- Every property an update moves gets its own confirmed change with the value it replaced, so an
-- audit reads the order as it was edited rather than as one rewritten document.
CREATE FUNCTION shop.orders_ops_change(placed public."order", who text, details jsonb) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    stamp text := shop.uid('ordch_');
    action_id text := shop.uid('ordchact_');
BEGIN
    INSERT INTO public.order_change (id, order_id, version, status, change_type,
        created_by, confirmed_by, confirmed_at)
    VALUES (stamp, placed.id, placed.version, 'confirmed', 'update_order', who, who, now());
    INSERT INTO public.order_change_action (id, order_id, version, order_change_id, reference,
        reference_id, action, details, applied)
    VALUES (action_id, placed.id, placed.version, stamp, 'order', placed.id,
        'UPDATE_ORDER_PROPERTIES',
        details || jsonb_build_object('action_id', action_id), true);
END;
$$;

CREATE FUNCTION shop.api_orderops_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    next_email text := body->>'email';
    next_locale text := body->>'locale';
    address jsonb;
    member text;
    shipping_id text;
    billing_id text;
    prior jsonb;
    written jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR body - ARRAY['email', 'locale', 'shipping_address', 'billing_address', 'metadata'] <> '{}'::jsonb
       OR (body ? 'email' AND (jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
           OR octet_length(next_email) > 254))
       OR (body ? 'locale' AND (jsonb_typeof(body->'locale') IS DISTINCT FROM 'string'
           OR octet_length(next_locale) > 12 OR next_locale COLLATE "C" !~ '^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$'))
       OR (body ? 'metadata' AND NOT shop.orders_ops_object(body->'metadata', 8192)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'email' AND next_email COLLATE "C" !~ '^[^@ ]+@[^@ ]*[.][^@ ]*$' THEN
        PERFORM shop.refuse('invalid_data', 'The email is not valid');
    END IF;
    FOREACH member IN ARRAY ARRAY['shipping_address', 'billing_address'] LOOP
        IF NOT (body ? member) THEN CONTINUE; END IF;
        address := body->member;
        IF NOT shop.orders_ops_object(address, 2048)
           OR (address ? 'country' AND (jsonb_typeof(address->'country') IS DISTINCT FROM 'string'
               OR address->>'country' COLLATE "C" !~ '^[a-z]{2}$'))
           OR (address ? 'country_code' AND (jsonb_typeof(address->'country_code') IS DISTINCT FROM 'string'
               OR address->>'country_code' COLLATE "C" !~ '^[A-Za-z]{2}$')) THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    placed := shop.orders_ops_lock(t, rid);
    IF placed.status IN ('canceled', 'archived') OR placed.metadata ? 'completed_at' THEN
        PERFORM shop.reject(409);
    END IF;
    IF next_locale IS NOT NULL AND NOT EXISTS (
        SELECT FROM public.store s
        JOIN public.store_locale link ON link.store_id = s.id AND link.deleted_at IS NULL
        JOIN public.locale l ON l.code = link.locale_code AND l.deleted_at IS NULL
        WHERE s.id = 'store_' || t AND s.deleted_at IS NULL
          AND (l.code = next_locale OR (l.code = 'en' AND next_locale = 'en-US'))
    ) THEN PERFORM shop.reject(400); END IF;

    shipping_id := placed.shipping_address_id;
    billing_id := placed.billing_address_id;
    IF body ? 'shipping_address' THEN
        prior := shop.orders_ops_address(placed.shipping_address_id);
        PERFORM shop.orders_ops_country(body->'shipping_address', prior);
        written := shop.orders_ops_write_address(placed, prior, body->'shipping_address');
        shipping_id := written->>'id';
        PERFORM shop.orders_ops_change(placed, who, jsonb_build_object(
            'type', 'shipping_address', 'old', prior, 'new', written));
    END IF;
    IF body ? 'billing_address' THEN
        prior := shop.orders_ops_address(placed.billing_address_id);
        PERFORM shop.orders_ops_country(body->'billing_address', prior);
        written := shop.orders_ops_write_address(placed, prior, body->'billing_address');
        billing_id := written->>'id';
        PERFORM shop.orders_ops_change(placed, who, jsonb_build_object(
            'type', 'billing_address', 'old', prior, 'new', written));
    END IF;
    IF next_email IS NOT NULL AND next_email IS DISTINCT FROM placed.email THEN
        PERFORM shop.orders_ops_change(placed, who, jsonb_build_object(
            'type', 'email', 'old', placed.email, 'new', next_email));
    END IF;
    IF next_locale IS NOT NULL AND next_locale IS DISTINCT FROM placed.locale THEN
        PERFORM shop.orders_ops_change(placed, who, jsonb_build_object(
            'type', 'locale', 'old', placed.locale, 'new', next_locale));
    END IF;

    UPDATE public."order" o SET
        email = coalesce(next_email, placed.email),
        locale = coalesce(next_locale, placed.locale),
        shipping_address_id = shipping_id,
        billing_address_id = billing_id,
        metadata = placed.metadata || CASE WHEN body ? 'metadata'
            THEN jsonb_build_object('admin_metadata', body->'metadata') ELSE '{}'::jsonb END,
        updated_at = now()
    WHERE o.id = placed.id RETURNING o.* INTO placed;
    RETURN jsonb_build_object('order', shop.orders_ops_view(placed));
END;
$$;

CREATE FUNCTION shop.api_orderops_archive(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.orders_ops_lock(t, rid);
BEGIN
    IF placed.status = 'archived' THEN PERFORM shop.reject(409); END IF;
    UPDATE public."order" o SET status = 'archived', updated_at = now(),
        metadata = placed.metadata || jsonb_build_object('status', 'archived', 'archived_at', now(),
            'fulfillment_status', coalesce(placed.metadata->'fulfillment_status', placed.metadata->'status'))
    WHERE o.id = placed.id RETURNING o.* INTO placed;
    RETURN jsonb_build_object('order', shop.orders_ops_view(placed));
END;
$$;

CREATE FUNCTION shop.api_orderops_complete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb AND body IS DISTINCT FROM '{"additional_data":[]}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    placed := shop.orders_ops_lock(t, rid);
    IF placed.metadata->>'status' IS DISTINCT FROM 'delivered' OR placed.metadata ? 'completed_at'
       OR placed.status IN ('archived', 'canceled') THEN
        PERFORM shop.reject(409);
    END IF;
    UPDATE public."order" o SET status = 'completed', updated_at = now(),
        metadata = placed.metadata || jsonb_build_object('status', 'completed', 'completed_at', now(),
            'fulfillment_status', 'delivered')
    WHERE o.id = placed.id RETURNING o.* INTO placed;
    RETURN jsonb_build_object('order', shop.orders_ops_view(placed));
END;
$$;

CREATE FUNCTION shop.api_orderops_credit_line(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    line_amount numeric;
    source_kind text := btrim(body->>'reference', E' \t\r\n');
    source_id text := btrim(body->>'reference_id', E' \t\r\n');
    credited numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['amount', 'reference', 'reference_id', 'metadata'] <> '{}'::jsonb
       OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number' OR body->>'amount' !~ '^[1-9][0-9]{0,9}$'
       OR jsonb_typeof(body->'reference') IS DISTINCT FROM 'string' OR octet_length(source_kind) NOT BETWEEN 1 AND 128
       OR jsonb_typeof(body->'reference_id') IS DISTINCT FROM 'string' OR octet_length(source_id) NOT BETWEEN 1 AND 128
       OR source_kind COLLATE "C" ~ '[[:cntrl:]]' OR source_id COLLATE "C" ~ '[[:cntrl:]]'
       OR (body ? 'metadata' AND NOT shop.orders_ops_object(body->'metadata', 8192)) THEN
        PERFORM shop.reject(400);
    END IF;
    line_amount := (body->>'amount')::numeric;
    IF line_amount > 1000000000 THEN PERFORM shop.reject(400); END IF;
    line_amount := line_amount / 100;

    placed := shop.orders_ops_lock(t, rid);
    IF placed.status IN ('canceled', 'archived') OR placed.metadata ? 'completed_at' THEN
        PERFORM shop.reject(409);
    END IF;
    SELECT coalesce(sum(c.amount), 0) INTO credited
    FROM public.order_credit_line c WHERE c.order_id = placed.id AND c.deleted_at IS NULL;

    IF (credited + line_amount <= (placed.metadata#>>'{quote,total}')::numeric / 100) IS NOT TRUE
       OR EXISTS (SELECT FROM public.order_credit_line c WHERE c.order_id = placed.id AND c.deleted_at IS NULL
                  AND c.reference = source_kind AND c.reference_id = source_id) THEN
        PERFORM shop.reject(409);
    END IF;
    INSERT INTO public.order_credit_line (id, order_id, amount, raw_amount, reference, reference_id, metadata, version)
    VALUES (shop.uid('ordercl_'), placed.id, line_amount, shop.raw(line_amount),
        source_kind, source_id, coalesce(body->'metadata', '{}'::jsonb), placed.version);

    PERFORM shop.refresh_order_summary(placed.id);
    RETURN jsonb_build_object('order', shop.orders_ops_view(placed));
END;
$$;

-- A cancellation settles what the order actually holds, so the reply reports the stored captures and
-- refunds of each payment rather than the bare collection summary the list projection carries. The
-- children stay scoped to the order's own tenant and currency and keep one entry per real record.
CREATE FUNCTION shop.orders_ops_collections(placed public."order") RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id', c.id, 'status', c.status, 'amount', trim_scale(c.amount * 100),
        'captured_amount', trim_scale(coalesce(c.captured_amount, 0) * 100),
        'refunded_amount', trim_scale(coalesce(c.refunded_amount, 0) * 100),
        'currency_code', c.currency_code,
        'payments', coalesce(paid.entries, '[]'::jsonb)) ORDER BY c.id), '[]'::jsonb)
    FROM public.order_payment_collection link
    JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        AND c.metadata->>'tenant' = placed.metadata->>'tenant'
    LEFT JOIN LATERAL (
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'id', p.id, 'amount', trim_scale(p.amount * 100), 'currency_code', p.currency_code,
            'captured_at', p.captured_at, 'canceled_at', p.canceled_at,
            'captures', coalesce(cut.entries, '[]'::jsonb),
            'refunds', coalesce(hit.entries, '[]'::jsonb)) ORDER BY p.created_at, p.id), '[]'::jsonb)
            AS entries
        FROM public.payment p
        LEFT JOIN LATERAL (
            SELECT coalesce(jsonb_agg(jsonb_build_object('id', k.id,
                'amount', trim_scale(k.amount * 100),
                'created_by', k.created_by, 'created_at', k.created_at)
                ORDER BY k.created_at, k.id), '[]'::jsonb) AS entries
            FROM public.capture k WHERE k.payment_id = p.id AND k.deleted_at IS NULL
        ) cut ON true
        LEFT JOIN LATERAL (
            SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id,
                'amount', trim_scale(r.amount * 100), 'status', r.status,
                'created_by', r.created_by, 'created_at', r.created_at)
                ORDER BY r.created_at, r.id), '[]'::jsonb) AS entries
            FROM public.refund r WHERE r.payment_id = p.id AND r.deleted_at IS NULL
                AND r.status IN ('pending', 'succeeded')
        ) hit ON true
        WHERE p.payment_collection_id = c.id AND p.deleted_at IS NULL
          AND p.currency_code = c.currency_code
    ) paid ON true
    WHERE link.order_id = placed.id AND link.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.api_post_orders_id_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    placed := shop.orders_ops_lock(t, rid);
    IF placed.status = 'canceled' OR placed.canceled_at IS NOT NULL THEN PERFORM shop.reject(400); END IF;
    -- A completed order is already settled, so its refusal has to tell the operator which process
    -- replaces cancellation. This wording alone reaches the typed reply, so an already canceled
    -- order or an open fulfillment below stays a plain 400 and is never read as this cause.
    IF placed.metadata ? 'completed_at' THEN
        PERFORM shop.refuse('not_allowed',
            'Cannot cancel a completed order. Please use the return process to handle refunds or exchanges.');
    END IF;
    IF EXISTS (
        SELECT FROM public.order_fulfillment link
        JOIN public.fulfillment f ON f.id = link.fulfillment_id
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
          AND f.deleted_at IS NULL AND f.canceled_at IS NULL
    ) THEN PERFORM shop.reject(400); END IF;

    PERFORM shop.fulfill(t, who, placed.id, '{"status":"cancelled"}');
    placed := shop.orders_ops_lock(t, rid);
    -- The reply reports the settlement the cancellation actually wrote: the stored captures, the
    -- refunds issued against them and the summary the credit lines cleared, in wire minor units.
    RETURN jsonb_build_object('order', shop.orders_ops_view(placed)
        || jsonb_build_object('summary', shop.admin_order_summary(shop.orders_ops_summary(placed)))
        || shop.admin_order_relations(placed, ARRAY['payment_status'])
        || jsonb_build_object('payment_collections', shop.orders_ops_collections(placed)));
END;
$$;
