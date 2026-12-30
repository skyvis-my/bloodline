-- p14 validation helpers for fulfillment sets, providers, stock locations,
-- shipping options, option types and shipping profiles.
-- Reuses existing Medusa public tables; all identifiers prefixed p14_.

-- Geo-zone type discriminator for fulfillment set service zones.
CREATE FUNCTION shop.p14_geo_zone_type_valid(kind text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT kind IN ('country', 'province', 'city', 'zip');
$$;

-- Validates postal_expression shape for zip-type geo zones.
CREATE FUNCTION shop.p14_postal_expression_valid(expr jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_typeof(expr) = 'object'
        AND expr ?& ARRAY['type', 'exp']
        AND expr - ARRAY['type', 'exp'] = '{}'::jsonb;
$$;

-- Validates a single geo zone object per Medusa spec A2/A3.
-- Returns null on success, error message on failure.
CREATE FUNCTION shop.p14_geo_zone_validate(item jsonb, pos integer) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    kind text := item->>'type';
    country text;
    province text;
    city_name text;
    postal jsonb;
BEGIN
    IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN
        RETURN 'geo_zones item must be an object';
    END IF;
    IF NOT shop.p14_geo_zone_type_valid(kind) THEN
        RETURN format('Invalid request: Field ''geo_zones, %s, type'' is required', pos);
    END IF;
    country := item->>'country_code';
    IF jsonb_typeof(item->'country_code') IS DISTINCT FROM 'string'
        OR country COLLATE "C" !~ '^[a-z]{2}$' THEN
        RETURN 'country_code must be a 2-letter lowercase ISO code';
    END IF;
    IF kind <> 'country' THEN
        province := item->>'province_code';
        IF jsonb_typeof(item->'province_code') IS DISTINCT FROM 'string'
            OR octet_length(province) > 64 THEN
            RETURN 'province_code must be a string up to 64 bytes';
        END IF;
    END IF;
    IF kind IN ('city', 'zip') THEN
        city_name := item->>'city';
        IF jsonb_typeof(item->'city') IS DISTINCT FROM 'string'
            OR octet_length(city_name) > 256 THEN
            RETURN 'city must be a string up to 256 bytes';
        END IF;
    END IF;
    IF kind = 'zip' THEN
        postal := item->'postal_expression';
        IF jsonb_typeof(postal) IS DISTINCT FROM 'object'
            OR octet_length(postal::text) > 2048 THEN
            RETURN 'postal_expression must be an object up to 2048 bytes';
        END IF;
        IF NOT shop.p14_postal_expression_valid(postal) THEN
            RETURN 'postal_expression requires type and exp fields';
        END IF;
    END IF;
    RETURN NULL;
END;
$$;

-- Validates geo_zones array for service zone creation/update.
CREATE FUNCTION shop.p14_geo_zones_array_valid(coverage jsonb, creating boolean) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    pos integer;
    err text;
BEGIN
    IF jsonb_typeof(coverage) IS DISTINCT FROM 'array' THEN
        RETURN 'geo_zones must be an array';
    END IF;
    IF jsonb_array_length(coverage) > 64 THEN
        RETURN 'geo_zones array limited to 64 items';
    END IF;
    FOR item, pos IN SELECT value, ordinality - 1
        FROM jsonb_array_elements(coverage) WITH ORDINALITY
    LOOP
        err := shop.p14_geo_zone_validate(item, pos);
        IF err IS NOT NULL THEN RETURN err; END IF;
    END LOOP;
    RETURN NULL;
END;
$$;

-- Price rule operator enum for shipping option prices (Medusa PricingRuleOperator).
CREATE FUNCTION shop.p14_price_rule_operator_valid(op text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT op IN ('eq', 'gt', 'lt', 'gte', 'lte');
$$;

-- Validates a single price rule per Medusa spec C8/C9/C10.
CREATE FUNCTION shop.p14_price_rule_validate(rule jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    attr text := rule->>'attribute';
    op text := rule->>'operator';
    val jsonb := rule->'value';
BEGIN
    IF jsonb_typeof(rule) IS DISTINCT FROM 'object' THEN
        RETURN 'price rule must be an object';
    END IF;
    IF attr IS DISTINCT FROM 'item_total' THEN
        RETURN 'price rule attribute must be item_total';
    END IF;
    IF NOT shop.p14_price_rule_operator_valid(op) THEN
        RETURN 'price rule operator must be one of eq, gt, lt, gte, lte';
    END IF;
    IF jsonb_typeof(val) IS DISTINCT FROM 'number' THEN
        RETURN 'price rule value must be a number';
    END IF;
    IF val::text !~ '^[0-9]{1,9}(\.[0-9]{1,6})?$' THEN
        RETURN 'price rule value out of range';
    END IF;
    IF (val)::numeric > 100000000 THEN
        RETURN 'price rule value exceeds maximum';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates prices array for shipping option create/update.
CREATE FUNCTION shop.p14_prices_array_valid(lane jsonb, creating boolean) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    err text;
    rules jsonb;
    rule jsonb;
BEGIN
    IF jsonb_typeof(lane) IS DISTINCT FROM 'array' THEN
        RETURN 'prices must be an array';
    END IF;
    IF jsonb_array_length(lane) > 32 THEN
        RETURN 'prices array limited to 32 items';
    END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(lane) LOOP
        IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN
            RETURN 'each price must be an object';
        END IF;
        -- Must have either currency_code or region_id (not both)
        IF NOT (item ? 'currency_code' OR item ? 'region_id') THEN
            RETURN 'each price requires currency_code or region_id';
        END IF;
        IF item ?& ARRAY['currency_code', 'region_id'] THEN
            RETURN 'cannot specify both currency_code and region_id';
        END IF;
        -- Amount validation
        IF item ? 'amount' THEN
            IF jsonb_typeof(item->'amount') IS DISTINCT FROM 'number' THEN
                RETURN 'price amount must be a number';
            END IF;
            IF item->>'amount' !~ '^[0-9]{1,9}$' THEN
                RETURN 'price amount out of range';
            END IF;
        END IF;
        -- Currency code validation
        IF item ? 'currency_code' THEN
            IF jsonb_typeof(item->'currency_code') IS DISTINCT FROM 'string'
                OR (item->>'currency_code') COLLATE "C" !~ '^[a-z]{3}$' THEN
                RETURN 'currency_code must be a 3-letter lowercase ISO code';
            END IF;
        END IF;
        -- Region ID validation
        IF item ? 'region_id' THEN
            IF jsonb_typeof(item->'region_id') IS DISTINCT FROM 'string'
                OR (item->>'region_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
                RETURN 'region_id must be a valid handle';
            END IF;
        END IF;
        -- Rules validation
        rules := coalesce(item->'rules', '[]'::jsonb);
        IF jsonb_typeof(rules) IS DISTINCT FROM 'array' THEN
            RETURN 'price rules must be an array';
        END IF;
        IF jsonb_array_length(rules) > 8 THEN
            RETURN 'price rules array limited to 8 items';
        END IF;
        FOR rule IN SELECT * FROM jsonb_array_elements(rules) LOOP
            err := shop.p14_price_rule_validate(rule);
            IF err IS NOT NULL THEN RETURN err; END IF;
        END LOOP;
    END LOOP;
    RETURN NULL;
END;
$$;

-- Shipping option type object validator (label, description, code).
CREATE FUNCTION shop.p14_shipping_option_type_object_valid(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'type must be an object';
    END IF;
    IF body - ARRAY['label', 'code', 'description'] <> '{}'::jsonb THEN
        RETURN 'type accepts only label, code, description';
    END IF;
    IF jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
        OR body->>'label' !~ '[^[:space:]]'
        OR octet_length(body->>'label') > 256 THEN
        RETURN 'type label must be a non-empty string up to 256 bytes';
    END IF;
    IF jsonb_typeof(body->'code') IS DISTINCT FROM 'string'
        OR body->>'code' !~ '[^[:space:]]'
        OR octet_length(body->>'code') > 256 THEN
        RETURN 'type code must be a non-empty string up to 256 bytes';
    END IF;
    IF body ? 'description' THEN
        IF jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
            OR octet_length(body->>'description') > 4096 THEN
            RETURN 'type description must be a string up to 4096 bytes';
        END IF;
    END IF;
    RETURN NULL;
END;
$$;

-- Validates shipping option create body per Medusa spec C5/C6/C12/C13.
CREATE FUNCTION shop.p14_shipping_option_create_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    missing_fields text;
    has_type boolean := body ? 'type';
    has_type_id boolean := body ? 'type_id';
    err text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Check required fields per Medusa C5
    SELECT string_agg(format('Field %L is required', field), '; ' ORDER BY pos)
        INTO missing_fields
    FROM (SELECT field, position
          FROM unnest(ARRAY['name', 'service_zone_id', 'shipping_profile_id',
                            'price_type', 'provider_id', 'prices'])
               WITH ORDINALITY AS required(field, pos)
          WHERE NOT body ? field
          ORDER BY position LIMIT 3) absent;
    IF missing_fields IS NOT NULL THEN
        RETURN 'Invalid request: ' || missing_fields;
    END IF;
    -- Exactly one of type or type_id per Medusa C12/C13
    IF has_type AND has_type_id THEN
        RETURN 'Invalid request: Exactly one of ''type'' or ''type_id'' must be provided, but not both';
    END IF;
    IF NOT has_type AND NOT has_type_id THEN
        RETURN 'Invalid request: Exactly one of ''type'' or ''type_id'' must be provided, but not both';
    END IF;
    -- Name validation
    IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR btrim(body->>'name') = ''
        OR octet_length(body->>'name') > 256 THEN
        RETURN 'name must be a non-empty string up to 256 bytes';
    END IF;
    -- service_zone_id validation
    IF jsonb_typeof(body->'service_zone_id') IS DISTINCT FROM 'string'
        OR (body->>'service_zone_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        RETURN 'service_zone_id must be a valid handle';
    END IF;
    -- shipping_profile_id validation
    IF jsonb_typeof(body->'shipping_profile_id') IS DISTINCT FROM 'string'
        OR (body->>'shipping_profile_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        RETURN 'shipping_profile_id must be a valid handle';
    END IF;
    -- provider_id validation
    IF jsonb_typeof(body->'provider_id') IS DISTINCT FROM 'string'
        OR btrim(body->>'provider_id') = ''
        OR octet_length(body->>'provider_id') > 64 THEN
        RETURN 'provider_id must be a non-empty string up to 64 bytes';
    END IF;
    -- price_type validation
    IF coalesce(body->>'price_type', '') NOT IN ('flat', 'calculated') THEN
        RETURN 'price_type must be flat or calculated';
    END IF;
    -- type object validation
    IF has_type THEN
        err := shop.p14_shipping_option_type_object_valid(body->'type');
        IF err IS NOT NULL THEN RETURN err; END IF;
    END IF;
    -- type_id validation
    IF has_type_id THEN
        IF jsonb_typeof(body->'type_id') IS DISTINCT FROM 'string'
            OR (body->>'type_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
            RETURN 'type_id must be a valid handle';
        END IF;
    END IF;
    -- prices validation
    err := shop.p14_prices_array_valid(body->'prices', true);
    IF err IS NOT NULL THEN RETURN err; END IF;
    -- metadata validation
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
            RETURN 'metadata must be an object';
        END IF;
        IF octet_length((body->'metadata')::text) > 8192 THEN
            RETURN 'metadata exceeds maximum size';
        END IF;
    END IF;
    -- data validation
    IF body ? 'data' THEN
        IF jsonb_typeof(body->'data') IS DISTINCT FROM 'object' THEN
            RETURN 'data must be an object';
        END IF;
        IF octet_length((body->'data')::text) > 8192 THEN
            RETURN 'data exceeds maximum size';
        END IF;
    END IF;
    RETURN NULL;
END;
$$;

-- Validates shipping option update body per Medusa spec C14/C18.
CREATE FUNCTION shop.p14_shipping_option_update_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    has_type boolean := body ? 'type';
    has_type_id boolean := body ? 'type_id';
    err text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Cannot provide both type and type_id per Medusa C18
    IF has_type AND has_type_id THEN
        RETURN 'Invalid request: Only one of ''type'' or ''type_id'' can be provided';
    END IF;
    -- Optional name validation
    IF body ? 'name' THEN
        IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
            OR btrim(body->>'name') = ''
            OR octet_length(body->>'name') > 256 THEN
            RETURN 'name must be a non-empty string up to 256 bytes';
        END IF;
    END IF;
    -- Optional provider_id validation
    IF body ? 'provider_id' THEN
        IF jsonb_typeof(body->'provider_id') IS DISTINCT FROM 'string'
            OR btrim(body->>'provider_id') = ''
            OR octet_length(body->>'provider_id') > 64 THEN
            RETURN 'provider_id must be a non-empty string up to 64 bytes';
        END IF;
    END IF;
    -- Optional price_type validation
    IF body ? 'price_type' THEN
        IF coalesce(body->>'price_type', '') NOT IN ('flat', 'calculated') THEN
            RETURN 'price_type must be flat or calculated';
        END IF;
    END IF;
    -- Optional type object validation
    IF has_type THEN
        err := shop.p14_shipping_option_type_object_valid(body->'type');
        IF err IS NOT NULL THEN RETURN err; END IF;
    END IF;
    -- Optional type_id validation
    IF has_type_id THEN
        IF jsonb_typeof(body->'type_id') IS DISTINCT FROM 'string'
            OR (body->>'type_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
            RETURN 'type_id must be a valid handle';
        END IF;
    END IF;
    -- Optional prices validation
    IF body ? 'prices' THEN
        err := shop.p14_prices_array_valid(body->'prices', false);
        IF err IS NOT NULL THEN RETURN err; END IF;
    END IF;
    -- Optional metadata validation
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
            RETURN 'metadata must be an object';
        END IF;
        IF octet_length((body->'metadata')::text) > 8192 THEN
            RETURN 'metadata exceeds maximum size';
        END IF;
    END IF;
    RETURN NULL;
END;
$$;

-- Validates stock location address per Medusa spec B3/B4.
CREATE FUNCTION shop.p14_stock_location_address_valid(addr jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    key text;
    value jsonb;
BEGIN
    IF jsonb_typeof(addr) IS DISTINCT FROM 'object' THEN
        RETURN 'address must be an object';
    END IF;
    -- Required fields
    IF NOT (addr ?& ARRAY['address_1', 'country_code']) THEN
        RETURN 'address requires address_1 and country_code';
    END IF;
    -- Allowed fields only
    IF addr - ARRAY['address_1', 'address_2', 'company', 'city', 'country_code',
                     'phone', 'province', 'postal_code', 'metadata'] <> '{}'::jsonb THEN
        RETURN 'address contains unrecognized fields';
    END IF;
    -- Validate each string field
    FOR key, value IN SELECT * FROM jsonb_each(addr) LOOP
        IF key = 'metadata' THEN
            IF jsonb_typeof(value) IS DISTINCT FROM 'object' THEN
                RETURN 'address metadata must be an object';
            END IF;
        ELSE
            IF jsonb_typeof(value) IS DISTINCT FROM 'string' THEN
                RETURN format('address field %I must be a string', key);
            END IF;
            IF value #>> '{}' !~ '[^[:space:]]' THEN
                RETURN format('address field %I must not be empty', key);
            END IF;
            IF octet_length(value #>> '{}') > 512 THEN
                RETURN format('address field %I exceeds 512 bytes', key);
            END IF;
        END IF;
    END LOOP;
    -- Country code format
    IF addr->>'country_code' COLLATE "C" !~ '^[A-Za-z]{2}$' THEN
        RETURN 'country_code must be a 2-letter ISO code';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates stock location create body per Medusa spec B3/B4/B5.
CREATE FUNCTION shop.p14_stock_location_create_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    err text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Required: name
    IF NOT (body ? 'name') THEN
        RETURN 'name is required';
    END IF;
    IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR body->>'name' !~ '[^[:space:]]'
        OR octet_length(body->>'name') > 512 THEN
        RETURN 'name must be a non-empty string up to 512 bytes';
    END IF;
    -- Optional: address
    IF body ? 'address' THEN
        err := shop.p14_stock_location_address_valid(body->'address');
        IF err IS NOT NULL THEN RETURN err; END IF;
    END IF;
    -- Optional: metadata
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
            RETURN 'metadata must be an object';
        END IF;
    END IF;
    -- No extra fields beyond name, address, metadata, id
    IF body - ARRAY['name', 'address', 'metadata', 'id'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in stock location body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates stock location update body per Medusa spec B10/B11/B12.
CREATE FUNCTION shop.p14_stock_location_update_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    err text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Optional: name
    IF body ? 'name' THEN
        IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
            OR body->>'name' !~ '[^[:space:]]'
            OR octet_length(body->>'name') > 512 THEN
            RETURN 'name must be a non-empty string up to 512 bytes';
        END IF;
    END IF;
    -- Optional: address
    IF body ? 'address' THEN
        err := shop.p14_stock_location_address_valid(body->'address');
        IF err IS NOT NULL THEN RETURN err; END IF;
    END IF;
    -- Optional: metadata
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
            RETURN 'metadata must be an object';
        END IF;
    END IF;
    -- No extra fields
    IF body - ARRAY['name', 'address', 'metadata'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in stock location update body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates fulfillment set create body per Medusa spec.
CREATE FUNCTION shop.p14_fulfillment_set_create_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Required: name, type
    IF NOT (body ?& ARRAY['name', 'type']) THEN
        RETURN 'name and type are required';
    END IF;
    IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR body->>'name' !~ '[^[:space:]]'
        OR octet_length(body->>'name') > 512 THEN
        RETURN 'name must be a non-empty string up to 512 bytes';
    END IF;
    IF body->>'type' NOT IN ('shipping', 'return', 'pickup') THEN
        RETURN 'type must be shipping, return or pickup';
    END IF;
    -- No extra fields
    IF body - ARRAY['name', 'type'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in fulfillment set body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates shipping profile create body per Medusa spec H1.
CREATE FUNCTION shop.p14_shipping_profile_create_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Required: name, type
    IF NOT (body ?& ARRAY['name', 'type']) THEN
        RETURN 'name and type are required';
    END IF;
    IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR body->>'name' !~ '[^[:space:]]'
        OR octet_length(body->>'name') > 256 THEN
        RETURN 'name must be a non-empty string up to 256 bytes';
    END IF;
    IF jsonb_typeof(body->'type') IS DISTINCT FROM 'string'
        OR body->>'type' !~ '[^[:space:]]'
        OR octet_length(body->>'type') > 64 THEN
        RETURN 'type must be a non-empty string up to 64 bytes';
    END IF;
    -- Optional: metadata
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
        RETURN 'metadata must be an object';
    END IF;
    -- No extra fields
    IF body - ARRAY['name', 'type', 'metadata'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in shipping profile body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates shipping profile update body per Medusa spec H1.
CREATE FUNCTION shop.p14_shipping_profile_update_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Optional: name
    IF body ? 'name' THEN
        IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
            OR body->>'name' !~ '[^[:space:]]'
            OR octet_length(body->>'name') > 256 THEN
            RETURN 'name must be a non-empty string up to 256 bytes';
        END IF;
    END IF;
    -- Optional: type
    IF body ? 'type' THEN
        IF jsonb_typeof(body->'type') IS DISTINCT FROM 'string'
            OR body->>'type' !~ '[^[:space:]]'
            OR octet_length(body->>'type') > 64 THEN
            RETURN 'type must be a non-empty string up to 64 bytes';
        END IF;
    END IF;
    -- Optional: metadata
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
            RETURN 'metadata must be an object';
        END IF;
    END IF;
    -- No extra fields
    IF body - ARRAY['name', 'type', 'metadata'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in shipping profile update body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates shipping option type create body per Medusa spec G1.
CREATE FUNCTION shop.p14_shipping_option_type_create_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Required: label, code
    IF NOT (body ?& ARRAY['label', 'code']) THEN
        RETURN 'label and code are required';
    END IF;
    IF jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
        OR body->>'label' !~ '[^[:space:]]'
        OR octet_length(body->>'label') > 256 THEN
        RETURN 'label must be a non-empty string up to 256 bytes';
    END IF;
    IF jsonb_typeof(body->'code') IS DISTINCT FROM 'string'
        OR body->>'code' !~ '[^[:space:]]'
        OR octet_length(body->>'code') > 256 THEN
        RETURN 'code must be a non-empty string up to 256 bytes';
    END IF;
    -- Optional: description
    IF body ? 'description' THEN
        IF jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
            OR octet_length(body->>'description') > 4096 THEN
            RETURN 'description must be a string up to 4096 bytes';
        END IF;
    END IF;
    -- No extra fields
    IF body - ARRAY['label', 'code', 'description'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in shipping option type body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates shipping option type update body per Medusa spec.
CREATE FUNCTION shop.p14_shipping_option_type_update_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Optional: label
    IF body ? 'label' THEN
        IF jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
            OR body->>'label' !~ '[^[:space:]]'
            OR octet_length(body->>'label') > 256 THEN
            RETURN 'label must be a non-empty string up to 256 bytes';
        END IF;
    END IF;
    -- Optional: code
    IF body ? 'code' THEN
        IF jsonb_typeof(body->'code') IS DISTINCT FROM 'string'
            OR body->>'code' !~ '[^[:space:]]'
            OR octet_length(body->>'code') > 256 THEN
            RETURN 'code must be a non-empty string up to 256 bytes';
        END IF;
    END IF;
    -- Optional: description
    IF body ? 'description' THEN
        IF jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
            OR octet_length(body->>'description') > 4096 THEN
            RETURN 'description must be a string up to 4096 bytes';
        END IF;
    END IF;
    -- No extra fields
    IF body - ARRAY['label', 'code', 'description'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in shipping option type update body';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates store shipping options query params per Medusa spec D3.
CREATE FUNCTION shop.p14_store_shipping_options_query_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'query parameters must be an object';
    END IF;
    -- Required: cart_id
    IF NOT (body ? 'cart_id') THEN
        RETURN 'Invalid request: Field ''cart_id'' is required';
    END IF;
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string'
        OR body->>'cart_id' !~ '[^[:space:]]' THEN
        RETURN 'cart_id must be a non-empty string';
    END IF;
    -- Optional: is_return
    IF body ? 'is_return' THEN
        IF body->>'is_return' NOT IN ('true', 'false') THEN
            RETURN 'is_return must be true or false';
        END IF;
    END IF;
    -- No extra fields (strict mode)
    IF body - ARRAY['cart_id', 'is_return'] <> '{}'::jsonb THEN
        RETURN 'unrecognized query parameters';
    END IF;
    RETURN NULL;
END;
$$;

-- Validates store calculate shipping option body per Medusa spec E2/E3.
CREATE FUNCTION shop.p14_store_calculate_shipping_validate(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        RETURN 'request body must be an object';
    END IF;
    -- Required: cart_id
    IF NOT (body ? 'cart_id') THEN
        RETURN 'cart_id is required';
    END IF;
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string'
        OR body->>'cart_id' !~ '[^[:space:]]' THEN
        RETURN 'cart_id must be a non-empty string';
    END IF;
    -- Optional: data
    IF body ? 'data' THEN
        IF jsonb_typeof(body->'data') IS DISTINCT FROM 'object' THEN
            RETURN 'data must be an object';
        END IF;
    END IF;
    -- No extra fields
    IF body - ARRAY['cart_id', 'data'] <> '{}'::jsonb THEN
        RETURN 'unrecognized fields in calculate body';
    END IF;
    RETURN NULL;
END;
$$;

-- Cross-tenant isolation check helper.
-- Returns true if the entity belongs to the given tenant.
CREATE FUNCTION shop.p14_tenant_check(t text, entity_id text, table_name text) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    found boolean;
BEGIN
    IF table_name = 'fulfillment_set' THEN
        SELECT EXISTS (
            SELECT 1 FROM public.fulfillment_set s
            WHERE s.id = shop.pid(t, entity_id)
              AND s.metadata->>'tenant' = t
              AND s.deleted_at IS NULL
        ) INTO found;
    ELSIF table_name = 'service_zone' THEN
        SELECT EXISTS (
            SELECT 1 FROM public.service_zone z
            JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id
            WHERE z.id = shop.pid(t, entity_id)
              AND s.metadata->>'tenant' = t
              AND z.deleted_at IS NULL
        ) INTO found;
    ELSIF table_name = 'stock_location' THEN
        SELECT EXISTS (
            SELECT 1 FROM public.stock_location l
            WHERE l.id = shop.catalog_location_key(t, entity_id)
              AND shop.catalog_location_owned(l, t)
              AND l.deleted_at IS NULL
        ) INTO found;
    ELSIF table_name = 'shipping_option' THEN
        SELECT EXISTS (
            SELECT 1 FROM public.shipping_option o
            WHERE o.id = shop.pid(t, entity_id)
              AND o.metadata->>'tenant' = t
              AND o.deleted_at IS NULL
        ) INTO found;
    ELSIF table_name = 'shipping_profile' THEN
        SELECT EXISTS (
            SELECT 1 FROM public.shipping_profile p
            WHERE p.id = shop.pid(t, entity_id)
              AND shop.shipping_registry_tenant(p.id) = t
              AND p.deleted_at IS NULL
        ) INTO found;
    ELSIF table_name = 'shipping_option_type' THEN
        SELECT EXISTS (
            SELECT 1 FROM public.shipping_option_type s
            WHERE s.id = shop.pid(t, entity_id)
              AND shop.shipping_registry_tenant(s.id) = t
              AND s.deleted_at IS NULL
        ) INTO found;
    ELSE
        found := false;
    END IF;
    RETURN found;
END;
$$;

-- Idempotency key format validation.
CREATE FUNCTION shop.p14_idempotency_key_valid(key text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT key ~ '^[a-zA-Z0-9_-]{1,128}$';
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
