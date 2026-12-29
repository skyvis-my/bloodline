GRANT UPDATE (email, locale, shipping_address_id, billing_address_id) ON public."order" TO shop;
GRANT SELECT, INSERT ON public.order_address TO shop;
GRANT SELECT (order_id, fulfillment_id, deleted_at) ON public.order_fulfillment TO shop;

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

CREATE FUNCTION shop.orders_ops_address(address_id text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(a.metadata->'admin_address',
        jsonb_strip_nulls(jsonb_build_object('id', a.id,
            'company', a.company, 'first_name', a.first_name, 'last_name', a.last_name,
            'address_1', a.address_1, 'address_2', a.address_2, 'city', a.city,
            'country_code', a.country_code, 'province', a.province, 'postal_code', a.postal_code,
            'phone', a.phone, 'metadata', a.metadata)))
    FROM public.order_address a WHERE a.id = address_id AND a.deleted_at IS NULL;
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
        'summary', (SELECT s.totals FROM public.order_summary s
            WHERE s.order_id = placed.id AND s.version = placed.version AND s.deleted_at IS NULL
            ORDER BY s.id LIMIT 1),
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

CREATE FUNCTION shop.orders_ops_write_address(placed public."order", address jsonb) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    handle text := shop.uid('ordaddr_');
BEGIN
    INSERT INTO public.order_address (
        id, customer_id, company, first_name, last_name, address_1, address_2, city,
        country_code, province, postal_code, phone, metadata
    ) VALUES (
        handle, placed.customer_id, address->>'company', address->>'first_name', address->>'last_name',
        coalesce(address->>'address_1', address->>'address'), address->>'address_2', address->>'city',
        coalesce(address->>'country_code', address->>'country'), address->>'province',
        address->>'postal_code', address->>'phone', jsonb_build_object('admin_address', address)
    );
    RETURN handle;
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
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR body - ARRAY['email', 'locale', 'shipping_address', 'billing_address', 'metadata'] <> '{}'::jsonb
       OR (body ? 'email' AND (jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
           OR octet_length(next_email) > 254 OR next_email !~ '^[^@ ]+@[^@ ]*[.][^@ ]*$'))
       OR (body ? 'locale' AND (jsonb_typeof(body->'locale') IS DISTINCT FROM 'string'
           OR octet_length(next_locale) > 12 OR next_locale COLLATE "C" !~ '^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$'))
       OR (body ? 'metadata' AND NOT shop.orders_ops_object(body->'metadata', 8192)) THEN
        PERFORM shop.reject(400);
    END IF;
    FOREACH member IN ARRAY ARRAY['shipping_address', 'billing_address'] LOOP
        IF NOT (body ? member) THEN CONTINUE; END IF;
        address := body->member;
        IF NOT shop.orders_ops_object(address, 2048)
           OR (address ? 'country' AND (jsonb_typeof(address->'country') IS DISTINCT FROM 'string'
               OR address->>'country' COLLATE "C" !~ '^[a-z]{2}$')) THEN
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

    UPDATE public."order" o SET
        email = coalesce(next_email, placed.email),
        locale = coalesce(next_locale, placed.locale),
        shipping_address_id = CASE WHEN body ? 'shipping_address'
            THEN shop.orders_ops_write_address(placed, body->'shipping_address') ELSE placed.shipping_address_id END,
        billing_address_id = CASE WHEN body ? 'billing_address'
            THEN shop.orders_ops_write_address(placed, body->'billing_address') ELSE placed.billing_address_id END,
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

CREATE FUNCTION shop.api_post_orders_id_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    placed := shop.orders_ops_lock(t, rid);
    IF placed.status = 'canceled' OR placed.canceled_at IS NOT NULL OR placed.metadata ? 'completed_at'
       OR EXISTS (
            SELECT FROM public.order_fulfillment link
            JOIN public.fulfillment f ON f.id = link.fulfillment_id
            WHERE link.order_id = placed.id AND link.deleted_at IS NULL
              AND f.deleted_at IS NULL AND f.canceled_at IS NULL
       ) THEN PERFORM shop.reject(400); END IF;

    PERFORM shop.fulfill(t, who, placed.id, '{"status":"cancelled"}');
    placed := shop.orders_ops_lock(t, rid);
    RETURN jsonb_build_object('order', shop.orders_ops_view(placed));
END;
$$;
