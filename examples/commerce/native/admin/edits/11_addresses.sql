-- The storefront address routines resolve authenticated accounts. Admin also
-- manages guest addresses, so resolve the tenant's customer before every operation.
CREATE FUNCTION shop.admin_address_document(a public.customer_address, customer public.customer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.address_document(a) ||
           jsonb_build_object('customer_id', shop.admin_customer_document(customer)->'id');
$$;

CREATE FUNCTION shop.admin_address_save(t text, rid text, target text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    legacy boolean := body ? 'name';
    customer public.customer;
    saved public.customer_address;
    field_key text;
    field_value jsonb;
    field_text text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
    THEN PERFORM shop.reject(400); END IF;

    IF legacy THEN
        IF NOT body ?& ARRAY['name','line1','line2','city','state','postal','country','phone']
           OR body - ARRAY['name','line1','line2','city','state','postal','country','phone'] <> '{}'::jsonb
           OR EXISTS (SELECT FROM jsonb_each(body) WHERE jsonb_typeof(value) <> 'string')
        THEN PERFORM shop.reject(400); END IF;
        body := jsonb_build_object('first_name', body->>'name', 'last_name', '',
            'address_1', body->>'line1', 'address_2', body->>'line2', 'city', body->>'city',
            'province', body->>'state', 'postal_code', body->>'postal',
            'country_code', body->>'country', 'phone', body->>'phone');
    END IF;

    IF body - ARRAY['address_name','company','first_name','last_name','address_1','address_2','city',
                    'province','postal_code','country_code','phone','metadata',
                    'is_default_billing','is_default_shipping'] <> '{}'::jsonb
    THEN PERFORM shop.reject(400); END IF;

    FOR field_key, field_value IN SELECT key, value FROM jsonb_each(body) LOOP
        IF field_key = 'metadata' THEN
            IF jsonb_typeof(field_value) <> 'object' THEN PERFORM shop.reject(400); END IF;
        ELSIF field_key IN ('is_default_billing', 'is_default_shipping') THEN
            IF jsonb_typeof(field_value) <> 'boolean' THEN PERFORM shop.reject(400); END IF;
        ELSE
            field_text := field_value #>> '{}';
            IF jsonb_typeof(field_value) <> 'string'
               OR octet_length(field_text) > (CASE
                    WHEN field_key IN ('first_name','last_name','address_1','address_2') THEN 256
                    WHEN field_key IN ('postal_code','phone') THEN 32
                    ELSE 128 END)
               OR (field_text <> '' AND field_text !~ '[^[:space:]]')
               OR (field_key IN ('address_1','city','postal_code') AND field_text = '')
               OR (field_key = 'country_code' AND field_text COLLATE "C" !~ '^[a-z]{2}$')
            THEN PERFORM shop.reject(400); END IF;
        END IF;
    END LOOP;

    customer := shop.admin_customer_lock(t, rid);
    IF target IS NOT NULL THEN
        SELECT a.* INTO saved FROM public.customer_address a
        WHERE a.id = target AND a.customer_id = customer.id AND a.deleted_at IS NULL
        FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    ELSE
        saved.id := shop.uid(CASE WHEN legacy THEN 'address_' ELSE 'addr_' END);
        saved.customer_id := customer.id;
        saved.is_default_billing := false;
        saved.is_default_shipping := false;
    END IF;

    saved := jsonb_populate_record(saved, body - 'metadata');
    IF octet_length(btrim(concat_ws(' ', saved.first_name, saved.last_name))) NOT BETWEEN 1 AND 256
       OR concat_ws(' ', saved.first_name, saved.last_name) !~ '[^[:space:]]'
    THEN PERFORM shop.reject(400); END IF;
    saved.metadata := coalesce(saved.metadata, '{}'::jsonb) || coalesce(body->'metadata', '{}'::jsonb);

    IF saved.is_default_shipping OR saved.is_default_billing THEN
        UPDATE public.customer_address a
        SET is_default_shipping = a.is_default_shipping AND NOT saved.is_default_shipping,
            is_default_billing = a.is_default_billing AND NOT saved.is_default_billing,
            updated_at = CURRENT_TIMESTAMP
        WHERE a.customer_id = customer.id AND a.id <> saved.id
          AND ((a.is_default_shipping AND saved.is_default_shipping)
               OR (a.is_default_billing AND saved.is_default_billing));
    END IF;

    IF target IS NULL THEN
        INSERT INTO public.customer_address (
            id, customer_id, address_name, company, first_name, last_name, address_1, address_2, city,
            province, postal_code, country_code, phone, metadata, is_default_billing, is_default_shipping
        ) VALUES (
            saved.id, saved.customer_id, saved.address_name, saved.company, saved.first_name, saved.last_name,
            saved.address_1, saved.address_2, saved.city, saved.province, saved.postal_code, saved.country_code,
            saved.phone, saved.metadata, saved.is_default_billing, saved.is_default_shipping
        ) RETURNING * INTO saved;
    ELSE
        UPDATE public.customer_address a
        SET address_name = saved.address_name, company = saved.company, first_name = saved.first_name,
            last_name = saved.last_name, address_1 = saved.address_1, address_2 = saved.address_2, city = saved.city,
            province = saved.province, postal_code = saved.postal_code, country_code = saved.country_code,
            phone = saved.phone, metadata = saved.metadata, is_default_billing = saved.is_default_billing,
            is_default_shipping = saved.is_default_shipping, updated_at = CURRENT_TIMESTAMP
        WHERE a.id = saved.id AND a.customer_id = customer.id AND a.deleted_at IS NULL
        RETURNING a.* INTO saved;
    END IF;

    IF legacy THEN
        RETURN jsonb_build_object('address', shop.admin_address_document(saved, customer));
    END IF;
    RETURN jsonb_build_object('customer', shop.admin_customer_details(customer, ARRAY['*addresses']));
END;
$$;

CREATE FUNCTION shop.api_get_customers_id_addresses(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
    take integer;
    skip integer;
    rows jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['limit', 'offset'] <> '{}'::jsonb
       OR EXISTS (SELECT FROM jsonb_each(body) WHERE jsonb_typeof(value) <> 'string' OR value = '""'::jsonb)
    THEN PERFORM shop.reject(400); END IF;
    take := shop.ops_page(body->>'limit', 50, 100);
    skip := shop.ops_page(body->>'offset', 0, 1000000);
    customer := shop.admin_customer_find(t, rid);
    SELECT coalesce(jsonb_agg(shop.admin_address_document(a, customer) ORDER BY a.id), '[]'::jsonb)
    INTO rows
    FROM (
        SELECT a.* FROM public.customer_address a
        WHERE a.customer_id = customer.id AND a.deleted_at IS NULL
        ORDER BY a.id LIMIT take OFFSET skip
    ) a;
    RETURN jsonb_build_object('addresses', rows, 'count',
        (SELECT count(*) FROM public.customer_address a
         WHERE a.customer_id = customer.id AND a.deleted_at IS NULL),
        'limit', take, 'offset', skip);
END $$;

CREATE FUNCTION shop.api_get_customers_id_addresses_address(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer := shop.admin_customer_find(t, rid);
    result jsonb;
BEGIN
    SELECT jsonb_build_object('address', shop.admin_address_document(a, customer)) INTO result
    FROM public.customer_address a WHERE a.id = sub_id AND a.customer_id = customer.id AND a.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_post_customers_id_addresses(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_address_save(t, rid, NULL, body);
$$;

CREATE FUNCTION shop.api_post_customers_id_addresses_address(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_address_save(t, rid, sub_id, body);
$$;

CREATE FUNCTION shop.api_delete_customers_id_addresses_address(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer := shop.admin_customer_lock(t, rid);
BEGIN
    UPDATE public.customer_address a
    SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP,
        is_default_billing = false, is_default_shipping = false
    WHERE a.id = sub_id AND a.customer_id = customer.id AND a.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', sub_id, 'object', 'customer_address', 'deleted', true,
        'parent', shop.admin_customer_details(customer, ARRAY['*addresses']),
        'address', jsonb_build_object('id', sub_id, 'deleted', true));
END;
$$;

GRANT UPDATE (country_code) ON public.customer_address TO shop;
