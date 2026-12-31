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

GRANT UPDATE (locale,sales_channel_id,region_id,currency_code) ON public.cart TO shop;

CREATE FUNCTION shop.contact(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    email_address text := body->>'email';
    shipping_id text;
    billing_id text;
    shipping_changed boolean := false;
    normalize_country boolean := false;
    billing_changed boolean := false;
    details jsonb;
    destination jsonb := body->'shipping_address';
    country_code text;
    sole_country text;
    next_locale text;
    next_channel text;
    area public.region;
    region_changed boolean := false;
    next_metadata jsonb;
BEGIN
    IF body ? 'promo_codes' AND body - 'promo_codes' = '{}'::jsonb THEN
        RETURN shop.cart_change_promotion_codes(t, who, rid, 'replace', body->'promo_codes');
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR body - ARRAY['email', 'shipping_address', 'billing_address', 'metadata', 'locale', 'promo_codes', 'sales_channel_id', 'region_id'] <> '{}'::jsonb
       OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object','null'))
       OR (body ? 'locale' AND (jsonb_typeof(body->'locale') NOT IN ('string','null')
           OR body->>'locale' COLLATE "C" !~ '^[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8}){0,3}$'))
       OR (body ? 'email' AND (jsonb_typeof(body->'email') <> 'string'
           OR octet_length(email_address) > 254
           OR email_address !~ '^[^@[:space:]]+@[^@[:space:]]*[.][^@[:space:]]*$')) THEN
        PERFORM shop.reject(400);
    END IF;

    locked_cart := shop.owned(t, who, rid);
    IF body ? 'region_id' THEN
        IF jsonb_typeof(body->'region_id') <> 'string' OR octet_length(body->>'region_id') NOT BETWEEN 1 AND 255
            THEN PERFORM shop.reject(400); END IF;
        area := shop.store_region(t, body->>'region_id');
        IF area.id IS NULL THEN PERFORM shop.reject(404); END IF;
        region_changed := area.id IS DISTINCT FROM locked_cart.region_id;
        IF region_changed THEN
            IF EXISTS (SELECT FROM public.cart_payment_collection link
                       WHERE link.cart_id = rid AND link.deleted_at IS NULL)
               OR EXISTS (SELECT FROM public.cart_line_item l WHERE l.cart_id = rid AND l.deleted_at IS NULL
                    AND NOT EXISTS (SELECT FROM shop.variant_base_price(l.variant_id, area.currency_code)))
                THEN PERFORM shop.reject(409); END IF;
            locked_cart.region_id := area.id;
            locked_cart.currency_code := area.currency_code;
        END IF;
    END IF;
    next_channel := locked_cart.sales_channel_id;
    IF body ? 'sales_channel_id' THEN
        IF jsonb_typeof(body->'sales_channel_id') <> 'string' THEN PERFORM shop.reject(400); END IF;
        next_channel := shop.pid(t,body->>'sales_channel_id');
        IF NOT coalesce(nullif(current_setting('shop.channels',true),'')::jsonb ? next_channel,false)
            THEN RAISE SQLSTATE 'BC423'; END IF;
        IF EXISTS (SELECT FROM public.cart_line_item l WHERE l.cart_id = rid AND l.deleted_at IS NULL
              AND NOT shop.channel_allows(l.product_id,next_channel)) THEN PERFORM shop.reject(409); END IF;
    END IF;
    next_locale := CASE WHEN body ? 'locale' THEN body->>'locale' ELSE locked_cart.locale END;
    next_metadata := locked_cart.metadata->'store_metadata';
    IF body ? 'metadata' THEN
        next_metadata := CASE WHEN body->'metadata' = 'null'::jsonb THEN 'null'::jsonb
            ELSE coalesce(nullif(next_metadata, 'null'::jsonb), '{}'::jsonb) || (body->'metadata') END;
        IF octet_length(next_metadata::text) > 2048 THEN PERFORM shop.reject(400); END IF;
    END IF;
    email_address := coalesce(email_address, locked_cart.email);
    shipping_id := locked_cart.shipping_address_id;
    billing_id := locked_cart.billing_address_id;
    IF region_changed OR (destination IS NOT NULL AND shipping_id IS NOT NULL) THEN
        normalize_country := locked_cart.metadata ? 'initial_country';
        locked_cart.metadata:=locked_cart.metadata-'initial_country';
    END IF;
    IF region_changed AND NOT body ? 'shipping_address' THEN
        SELECT min(code) INTO sole_country FROM shop.region_countries(area) code HAVING count(*)=1;
        IF sole_country IS NOT NULL THEN
            destination:=jsonb_build_object('country_code',sole_country);
        ELSE
            shipping_id:=NULL;
        END IF;
    END IF;
    IF destination IS NOT NULL THEN
        country_code:=lower(coalesce(destination->>'country_code',destination->>'country') COLLATE "C");
        IF country_code IS NULL OR country_code COLLATE "C" !~ '^[a-z]{2}$' THEN PERFORM shop.reject(400); END IF;
        IF destination ? 'country_code' THEN
            destination:=destination || jsonb_build_object('country_code',country_code);
        END IF;
        IF locked_cart.region_id IS NOT NULL THEN
            IF area.id IS NULL THEN area:=shop.store_region(t,locked_cart.region_id); END IF;
            IF area.id IS NULL THEN PERFORM shop.reject(400); END IF;
            IF EXISTS (SELECT FROM shop.region_countries(area))
               AND country_code NOT IN (SELECT shop.region_countries(area)) THEN
                RAISE SQLSTATE 'BC444' USING MESSAGE='Country with code ' || country_code || ' is not within region ' || area.name;
            END IF;
        END IF;
        SELECT a.address_id, a.changed INTO shipping_id, shipping_changed
        FROM shop.save_cart_address(shipping_id, destination, true) a;
    END IF;
    IF body ? 'billing_address' THEN
        SELECT a.address_id, a.changed INTO billing_id, billing_changed
        FROM shop.save_cart_address(billing_id, body->'billing_address', false) a;
    END IF;

    IF region_changed OR email_address IS DISTINCT FROM locked_cart.email OR shipping_changed OR normalize_country OR billing_changed
       OR next_channel IS DISTINCT FROM locked_cart.sales_channel_id
       OR next_locale IS DISTINCT FROM locked_cart.locale
       OR next_metadata IS DISTINCT FROM locked_cart.metadata->'store_metadata' THEN
        PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
        details := coalesce(nullif(locked_cart.metadata->'details', 'null'::jsonb), '{}'::jsonb);
        IF region_changed THEN
            details := details - 'option_id';
            locked_cart.metadata := locked_cart.metadata - 'delivery_choices';
            details := details - ARRAY['country','address','province'];
            shipping_changed := shipping_id IS NOT NULL;
        END IF;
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
        UPDATE public.cart SET region_id = locked_cart.region_id, currency_code = locked_cart.currency_code,
            email = email_address, locale = next_locale, sales_channel_id = next_channel,
            shipping_address_id = shipping_id, billing_address_id = billing_id,
            metadata = locked_cart.metadata || jsonb_build_object(
                'store_metadata', next_metadata, 'details', details, 'version', (locked_cart.metadata->>'version')::bigint + 1,
                'quote', CASE WHEN body - 'locale' = '{}'::jsonb THEN locked_cart.metadata->'quote' END),
            updated_at = statement_timestamp()
        WHERE id = locked_cart.id;
    END IF;
    IF body ? 'promo_codes' THEN
        RETURN shop.cart_change_promotion_codes(t, who, rid, 'replace', body->'promo_codes');
    END IF;
    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;

CREATE FUNCTION shop.link_customer(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    linked_customer text;
    account_email text;
BEGIN
    IF coalesce(body, '{}'::jsonb) <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    locked_cart := shop.owned(t, who, rid);
    linked_customer := shop.address_owner(t, who);

    IF locked_cart.customer_id IS DISTINCT FROM linked_customer THEN
        PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
        SELECT email INTO STRICT account_email FROM public.customer WHERE id = linked_customer;
        UPDATE public.cart SET customer_id = linked_customer, email = account_email,
            metadata = locked_cart.metadata || jsonb_build_object(
                'details', CASE WHEN jsonb_typeof(locked_cart.metadata->'details') = 'object'
                    THEN (locked_cart.metadata->'details') || jsonb_build_object('email',account_email) END,
                'version', (locked_cart.metadata->>'version')::bigint + 1, 'quote', NULL),
            updated_at = statement_timestamp()
        WHERE id = locked_cart.id;
    END IF;
    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;
