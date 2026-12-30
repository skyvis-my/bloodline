CREATE FUNCTION shop.tax_province(value text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN btrim(value) COLLATE "C" ~ '^[A-Za-z][A-Za-z0-9_-]{0,13}$'
        THEN lower(btrim(value) COLLATE "C") END
$$;

CREATE FUNCTION shop.quote_destination(held public.cart, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    province text;
BEGIN
    IF body ? 'province' THEN
        province := shop.tax_province(body->>'province');
        IF jsonb_typeof(body->'province') IS DISTINCT FROM 'string' OR province IS NULL THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        SELECT shop.tax_province(a.province) INTO province
        FROM public.cart_address a
        WHERE a.id = held.shipping_address_id AND a.deleted_at IS NULL
            AND a.country_code = body->>'country';
    END IF;
    IF province IS NOT NULL THEN
        RETURN body || jsonb_build_object('province', province);
    END IF;
    RETURN body;
END;
$$;

CREATE FUNCTION shop.save_cart_address(previous_id text, body jsonb, shipping boolean)
RETURNS TABLE (address_id text, changed boolean)
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    existing public.cart_address;
    proposed public.cart_address;
    country text := coalesce(body->>'country_code', body->>'country');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR octet_length(body::text) > 2048
       OR body - ARRAY['company', 'first_name', 'last_name', 'address_1', 'address_2',
                       'city', 'country_code', 'province', 'postal_code', 'phone', 'metadata',
                       'country', 'address', 'line1', 'line2', 'state', 'postal'] <> '{}'::jsonb
       OR ((shipping OR body ?| ARRAY['country_code', 'country'])
           AND (country COLLATE "C" ~ '^[a-z]{2}$') IS NOT TRUE)
       OR (body ?& ARRAY['country_code', 'country'] AND body->'country_code' <> body->'country') THEN
        PERFORM shop.reject(400);
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_each(body)
        WHERE jsonb_typeof(value) <> CASE WHEN key = 'metadata' THEN 'object' ELSE 'string' END
    ) THEN
        PERFORM shop.reject(400);
    END IF;

    proposed := jsonb_populate_record(NULL::public.cart_address, body);
    proposed.country_code := country;
    proposed.address_1 := coalesce(proposed.address_1, body->>'address', body->>'line1');
    proposed.address_2 := coalesce(proposed.address_2, body->>'line2');
    proposed.province := coalesce(proposed.province, body->>'state');
    proposed.postal_code := coalesce(proposed.postal_code, body->>'postal');

    IF shipping AND body ?& ARRAY['province', 'state'] AND
       lower(btrim(body->>'province') COLLATE "C") <> lower(btrim(body->>'state') COLLATE "C") THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT a.* INTO existing FROM public.cart_address a
    WHERE a.id = previous_id AND a.deleted_at IS NULL;
    IF NOT FOUND THEN
        address_id := shop.uid('caaddr_');
        changed := true;
        INSERT INTO public.cart_address (id, company, first_name, last_name, address_1, address_2,
                                        city, country_code, province, postal_code, phone, metadata)
        VALUES (address_id, proposed.company, proposed.first_name, proposed.last_name, proposed.address_1,
                proposed.address_2, proposed.city, proposed.country_code, proposed.province,
                proposed.postal_code, proposed.phone, proposed.metadata);
    ELSE
        address_id := existing.id;
        proposed.id := existing.id;
        proposed.customer_id := existing.customer_id;
        proposed.created_at := existing.created_at;
        proposed.updated_at := existing.updated_at;
        changed := existing IS DISTINCT FROM proposed;
        IF changed THEN
            UPDATE public.cart_address SET
                company = proposed.company, first_name = proposed.first_name, last_name = proposed.last_name,
                address_1 = proposed.address_1, address_2 = proposed.address_2, city = proposed.city,
                country_code = proposed.country_code, province = proposed.province, postal_code = proposed.postal_code,
                phone = proposed.phone, metadata = proposed.metadata, updated_at = statement_timestamp()
            WHERE id = address_id AND deleted_at IS NULL;
        END IF;
    END IF;
    RETURN NEXT;
END;
$$;

CREATE FUNCTION shop.contact(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    email_address text := body->>'email';
    shipping_id text;
    billing_id text;
    shipping_changed boolean := false;
    billing_changed boolean := false;
    details jsonb;
    destination jsonb := body->'shipping_address';
BEGIN
    IF body ? 'promo_codes' AND body - 'promo_codes' = '{}'::jsonb THEN
        RETURN shop.cart_change_promotion_codes(t, who, rid, 'replace', body->'promo_codes');
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR body - ARRAY['email', 'shipping_address', 'billing_address'] <> '{}'::jsonb
       OR (body ? 'email' AND (jsonb_typeof(body->'email') <> 'string'
           OR octet_length(email_address) > 254
           OR email_address !~ '^[^@[:space:]]+@[^@[:space:]]*[.][^@[:space:]]*$')) THEN
        PERFORM shop.reject(400);
    END IF;

    locked_cart := shop.owned(t, who, rid);
    email_address := coalesce(email_address, locked_cart.email);
    shipping_id := locked_cart.shipping_address_id;
    billing_id := locked_cart.billing_address_id;
    IF body ? 'shipping_address' THEN
        SELECT a.address_id, a.changed INTO shipping_id, shipping_changed
        FROM shop.save_cart_address(shipping_id, destination, true) a;
    END IF;
    IF body ? 'billing_address' THEN
        SELECT a.address_id, a.changed INTO billing_id, billing_changed
        FROM shop.save_cart_address(billing_id, body->'billing_address', false) a;
    END IF;

    IF email_address IS DISTINCT FROM locked_cart.email OR shipping_changed OR billing_changed THEN
        PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
        details := coalesce(nullif(locked_cart.metadata->'details', 'null'::jsonb), '{}'::jsonb);
        IF body ? 'email' THEN
            details := details || jsonb_build_object('email', email_address);
        END IF;
        IF shipping_changed THEN
            SELECT (CASE WHEN details ? 'coupons' THEN '{}'::jsonb ELSE jsonb_build_object('coupon', '') END)
                || (details - 'province') ||
                jsonb_build_object('country', a.country_code, 'address', a.address_1)
                || jsonb_strip_nulls(jsonb_build_object('province', shop.tax_province(a.province)))
            INTO details
            FROM public.cart_address a WHERE a.id = shipping_id AND a.deleted_at IS NULL;
        END IF;
        UPDATE public.cart SET email = email_address,
            shipping_address_id = shipping_id, billing_address_id = billing_id,
            metadata = locked_cart.metadata || jsonb_build_object(
                'details', details, 'version', (locked_cart.metadata->>'version')::bigint + 1, 'quote', NULL),
            updated_at = statement_timestamp()
        WHERE id = locked_cart.id;
    END IF;
    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;

CREATE FUNCTION shop.link_customer(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    linked_customer text;
BEGIN
    IF coalesce(body, '{}'::jsonb) <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    locked_cart := shop.owned(t, who, rid);
    linked_customer := shop.address_owner(t, who);

    IF locked_cart.customer_id IS DISTINCT FROM linked_customer THEN
        PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
        UPDATE public.cart SET customer_id = linked_customer,
            metadata = locked_cart.metadata || jsonb_build_object(
                'version', (locked_cart.metadata->>'version')::bigint + 1, 'quote', NULL),
            updated_at = statement_timestamp()
        WHERE id = locked_cart.id;
    END IF;
    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;
