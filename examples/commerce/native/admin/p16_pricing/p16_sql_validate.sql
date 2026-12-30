-- P16 Pricing: Request validation helpers for price lists, price preferences,
-- tax regions, sales channels and currency catalog access.
-- All identifiers prefixed with p16_ to avoid collision with other lanes.

-- Validate a Medusa-style price list body for POST /admin/price-lists
-- Returns true if valid, otherwise calls shop.reject(400).
CREATE FUNCTION shop.p16_validate_pricelist_body(body jsonb, creating boolean)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    has_title boolean;
    has_name boolean;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Determine if this is Medusa-style (title) or catalog-style (name)
    has_title := body ? 'title';
    has_name := body ? 'name';

    IF creating AND NOT has_title AND NOT has_name THEN
        PERFORM shop.reject(400);
    END IF;

    -- Medusa-style validation
    IF has_title THEN
        IF jsonb_typeof(body->'title') <> 'string'
           OR octet_length(body->>'title') > 256
           OR body->>'title' !~ '[^[:space:]]' THEN
            PERFORM shop.reject(400);
        END IF;

        -- description is optional but must be string if present
        IF body ? 'description' AND jsonb_typeof(body->'description') <> 'string' THEN
            PERFORM shop.reject(400);
        END IF;

        -- type must be one of: sale, override (Medusa enums)
        IF body ? 'type' THEN
            IF jsonb_typeof(body->'type') <> 'string'
               OR body->>'type' NOT IN ('sale', 'override') THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;

        -- status must be one of: active, draft (Medusa enums)
        IF body ? 'status' THEN
            IF jsonb_typeof(body->'status') <> 'string'
               OR body->>'status' NOT IN ('active', 'draft') THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;

        -- starts_at and ends_at must be valid ISO 8601 timestamps if present
        IF body ? 'starts_at' THEN
            IF jsonb_typeof(body->'starts_at') <> 'string'
               OR body->>'starts_at' !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$' THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;

        IF body ? 'ends_at' THEN
            IF jsonb_typeof(body->'ends_at') IS DISTINCT FROM 'null' THEN
                IF jsonb_typeof(body->'ends_at') <> 'string'
                   OR body->>'ends_at' !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$' THEN
                    PERFORM shop.reject(400);
                END IF;
            END IF;
        END IF;

        -- rules must be object with customer.groups.id array if present
        IF body ? 'rules' THEN
            IF jsonb_typeof(body->'rules') <> 'object' THEN
                PERFORM shop.reject(400);
            END IF;
            IF body->'rules' ? 'customer.groups.id' THEN
                IF jsonb_typeof(body->'rules'->'customer.groups.id') <> 'array'
                   OR jsonb_array_length(body->'rules'->'customer.groups.id') > 64
                   OR EXISTS (
                       SELECT FROM jsonb_array_elements(body->'rules'->'customer.groups.id') AS g(value)
                       WHERE jsonb_typeof(g.value) <> 'string'
                          OR (g.value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
                   ) THEN
                    PERFORM shop.reject(400);
                END IF;
            END IF;
        END IF;

        -- metadata must be object if present
        IF body ? 'metadata' AND jsonb_typeof(body->'metadata') <> 'object' THEN
            PERFORM shop.reject(400);
        END IF;

        -- prices array validation (max 64 entries)
        IF body ? 'prices' THEN
            IF jsonb_typeof(body->'prices') <> 'array'
               OR jsonb_array_length(body->'prices') > 64 THEN
                PERFORM shop.reject(400);
            END IF;
            -- Each price entry validated by caller with variant/region existence checks
        END IF;
    END IF;

    -- Catalog-style validation (name-based)
    IF has_name THEN
        IF jsonb_typeof(body->'name') <> 'string'
           OR octet_length(body->>'name') > 256
           OR body->>'name' !~ '[^[:space:]]' THEN
            PERFORM shop.reject(400);
        END IF;

        -- currency required for catalog style
        IF NOT (body ? 'currency') OR jsonb_typeof(body->'currency') <> 'string'
           OR (body->>'currency') COLLATE "C" !~ '^[a-z]{3}$' THEN
            PERFORM shop.reject(400);
        END IF;

        -- prices array for catalog style
        IF body ? 'prices' THEN
            IF jsonb_typeof(body->'prices') <> 'array'
               OR jsonb_array_length(body->'prices') > 64 THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_pricelist_body(jsonb, boolean) FROM PUBLIC;

-- Validate a single price entry within a price list
-- amount is in major units per Medusa convention
CREATE FUNCTION shop.p16_validate_price_entry(entry jsonb, tenant text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    variant_id text;
    currency_code text;
    amount_val numeric;
    min_qty integer;
    max_qty integer;
    rules_obj jsonb;
BEGIN
    IF jsonb_typeof(entry) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- variant_id required
    IF NOT (entry ? 'variant_id') OR jsonb_typeof(entry->'variant_id') <> 'string'
       OR (entry->>'variant_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- currency_code required, 3 lowercase letters
    IF NOT (entry ? 'currency_code') OR jsonb_typeof(entry->'currency_code') <> 'string'
       OR (entry->>'currency_code') COLLATE "C" !~ '^[a-z]{3}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- amount required, must be non-negative number
    IF NOT (entry ? 'amount') OR jsonb_typeof(entry->'amount') IS DISTINCT FROM 'number' THEN
        PERFORM shop.reject(400);
    END IF;
    amount_val := (entry->>'amount')::numeric;
    IF amount_val < 0 OR amount_val > 999999999.99 THEN
        PERFORM shop.reject(400);
    END IF;

    -- min_quantity optional, must be positive integer if present
    IF entry ? 'min_quantity' THEN
        IF jsonb_typeof(entry->'min_quantity') IS DISTINCT FROM 'null' THEN
            IF jsonb_typeof(entry->'min_quantity') <> 'number'
               OR (entry->>'min_quantity') COLLATE "C" !~ '^[0-9]{1,9}$' THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;

    -- max_quantity optional, must be positive integer if present
    IF entry ? 'max_quantity' THEN
        IF jsonb_typeof(entry->'max_quantity') IS DISTINCT FROM 'null' THEN
            IF jsonb_typeof(entry->'max_quantity') <> 'number'
               OR (entry->>'max_quantity') COLLATE "C" !~ '^[0-9]{1,9}$' THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;

    -- Validate min <= max if both present
    IF entry ? 'min_quantity' AND entry ? 'max_quantity'
       AND jsonb_typeof(entry->'min_quantity') IS DISTINCT FROM 'null'
       AND jsonb_typeof(entry->'max_quantity') IS DISTINCT FROM 'null' THEN
        min_qty := (entry->>'min_quantity')::integer;
        max_qty := (entry->>'max_quantity')::integer;
        IF min_qty > max_qty THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- rules optional, must be object
    IF entry ? 'rules' THEN
        IF jsonb_typeof(entry->'rules') <> 'object' THEN
            PERFORM shop.reject(400);
        END IF;
        rules_obj := entry->'rules';
        -- region_id rule validation
        IF rules_obj ? 'region_id' THEN
            IF jsonb_typeof(rules_obj->'region_id') <> 'string'
               OR (rules_obj->>'region_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
                PERFORM shop.reject(400);
            END IF;
            -- Caller must verify region exists for tenant
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_price_entry(jsonb, text) FROM PUBLIC;

-- Validate price preference body for POST /admin/price-preferences
CREATE FUNCTION shop.p16_validate_price_preference_body(body jsonb, creating boolean)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- attribute required for creation, optional for update
    IF creating AND (NOT (body ? 'attribute') OR jsonb_typeof(body->'attribute') <> 'string'
       OR octet_length(body->>'attribute') > 128 OR body->>'attribute' !~ '[^[:space:]]') THEN
        PERFORM shop.reject(400);
    END IF;

    -- value required for creation, optional for update
    IF creating AND (NOT (body ? 'value') OR jsonb_typeof(body->'value') <> 'string'
       OR octet_length(body->>'value') > 256) THEN
        PERFORM shop.reject(400);
    END IF;

    -- is_tax_inclusive optional, defaults to false, must be boolean if present
    IF body ? 'is_tax_inclusive' AND jsonb_typeof(body->'is_tax_inclusive') <> 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;

    -- No extra fields allowed beyond attribute, value, is_tax_inclusive
    IF body - ARRAY['attribute', 'value', 'is_tax_inclusive'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_price_preference_body(jsonb, boolean) FROM PUBLIC;

-- Validate tax region body for POST /admin/tax-regions
-- Country-level requires provider_id; province-level requires parent_id
CREATE FUNCTION shop.p16_validate_tax_region_body(body jsonb, creating boolean)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    has_parent boolean;
    has_provider boolean;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- country_code required, 2 lowercase letters
    IF NOT (body ? 'country_code') OR jsonb_typeof(body->'country_code') <> 'string'
       OR (body->>'country_code') COLLATE "C" !~ '^[a-z]{2}$' THEN
        PERFORM shop.reject(400);
    END IF;

    has_parent := body ? 'parent_id';
    has_provider := body ? 'provider_id';

    -- Province-level (has parent_id): provider_id not required
    -- Country-level (no parent_id): provider_id required
    IF creating AND NOT has_parent AND NOT has_provider THEN
        PERFORM shop.reject(400);
    END IF;

    -- parent_id if present must be valid ID format
    IF has_parent THEN
        IF jsonb_typeof(body->'parent_id') <> 'string'
           OR (body->>'parent_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- provider_id if present must be valid
    IF has_provider THEN
        IF jsonb_typeof(body->'provider_id') <> 'string'
           OR (body->>'provider_id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- province_code optional, alphanumeric
    IF body ? 'province_code' THEN
        IF jsonb_typeof(body->'province_code') <> 'string'
           OR (body->>'province_code') COLLATE "C" !~ '^[A-Za-z0-9]{1,64}$' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- metadata optional, must be object
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') <> 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- For updates, only allow province_code, provider_id, metadata
    IF NOT creating THEN
        IF body - ARRAY['province_code', 'provider_id', 'metadata'] <> '{}' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_tax_region_body(jsonb, boolean) FROM PUBLIC;

-- Validate sales channel body for POST /admin/sales-channels
CREATE FUNCTION shop.p16_validate_sales_channel_body(body jsonb, creating boolean)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- name required for creation, must be non-empty string
    IF creating AND (NOT (body ? 'name') OR jsonb_typeof(body->'name') <> 'string'
       OR octet_length(body->>'name') > 256 OR body->>'name' !~ '[^[:space:]]') THEN
        PERFORM shop.reject(400);
    END IF;

    -- description optional, must be string if present
    IF body ? 'description' THEN
        IF jsonb_typeof(body->'description') <> 'string'
           OR octet_length(body->>'description') > 4096 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- is_disabled optional, must be boolean if present
    IF body ? 'is_disabled' AND jsonb_typeof(body->'is_disabled') <> 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;

    -- For creation, no extra fields beyond name, description, is_disabled, id
    IF creating THEN
        IF body - ARRAY['name', 'description', 'is_disabled', 'id'] <> '{}' THEN
            PERFORM shop.reject(400);
        END IF;
        -- id if provided must be valid format
        IF body ? 'id' THEN
            IF jsonb_typeof(body->'id') <> 'string'
               OR (body->>'id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;

    -- For updates, allow name, description, is_disabled, metadata
    IF NOT creating THEN
        IF body - ARRAY['name', 'description', 'is_disabled', 'metadata'] <> '{}' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_sales_channel_body(jsonb, boolean) FROM PUBLIC;

-- Validate batch price operations body for POST /admin/price-lists/:id/prices/batch
CREATE FUNCTION shop.p16_validate_price_batch_body(body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    creates jsonb;
    updates jsonb;
    deletes jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- At least one of create, update, delete must be present
    IF NOT (body ?| ARRAY['create', 'update', 'delete']) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Only these keys allowed
    IF body - ARRAY['create', 'update', 'delete'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- create array validation
    IF body ? 'create' THEN
        creates := body->'create';
        IF jsonb_typeof(creates) <> 'array' OR jsonb_array_length(creates) > 100 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- update array validation
    IF body ? 'update' THEN
        updates := body->'update';
        IF jsonb_typeof(updates) <> 'array' OR jsonb_array_length(updates) > 100 THEN
            PERFORM shop.reject(400);
        END IF;
        -- Each update must have id field
        IF EXISTS (
            SELECT FROM jsonb_array_elements(updates) AS u(value)
            WHERE NOT (u.value ? 'id') OR jsonb_typeof(u.value->'id') <> 'string'
        ) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- delete array validation
    IF body ? 'delete' THEN
        deletes := body->'delete';
        IF jsonb_typeof(deletes) <> 'array' OR jsonb_array_length(deletes) > 100
           OR jsonb_array_length(deletes) = 0 THEN
            PERFORM shop.reject(400);
        END IF;
        -- Each delete entry must be a string (price ID)
        IF EXISTS (
            SELECT FROM jsonb_array_elements(deletes) AS d(value)
            WHERE jsonb_typeof(d.value) <> 'string'
               OR (d.value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        ) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_price_batch_body(jsonb) FROM PUBLIC;

-- Validate product removal body for POST /admin/price-lists/:id/products
CREATE FUNCTION shop.p16_validate_product_removal_body(body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    remove_ids jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR NOT (body ? 'remove') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Only remove key allowed
    IF body - 'remove' <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    remove_ids := body->'remove';
    IF jsonb_typeof(remove_ids) <> 'array' OR jsonb_array_length(remove_ids) = 0
       OR jsonb_array_length(remove_ids) > 100 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Each product ID must be valid format
    IF EXISTS (
        SELECT FROM jsonb_array_elements(remove_ids) AS p(value)
        WHERE jsonb_typeof(p.value) <> 'string'
           OR (p.value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
    ) THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_product_removal_body(jsonb) FROM PUBLIC;

-- Validate sales channel product management body for POST /admin/sales-channels/:id/products
CREATE FUNCTION shop.p16_validate_channel_products_body(body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    add_ids jsonb;
    remove_ids jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- At least one of add or remove must be present
    IF NOT (body ?| ARRAY['add', 'remove']) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Only add and remove keys allowed
    IF body - ARRAY['add', 'remove'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- add array validation
    IF body ? 'add' THEN
        add_ids := body->'add';
        IF jsonb_typeof(add_ids) <> 'array' OR jsonb_array_length(add_ids) = 0
           OR jsonb_array_length(add_ids) > 100 THEN
            PERFORM shop.reject(400);
        END IF;
        IF EXISTS (
            SELECT FROM jsonb_array_elements(add_ids) AS a(value)
            WHERE jsonb_typeof(a.value) <> 'string'
               OR (a.value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        ) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- remove array validation
    IF body ? 'remove' THEN
        remove_ids := body->'remove';
        IF jsonb_typeof(remove_ids) <> 'array' OR jsonb_array_length(remove_ids) = 0
           OR jsonb_array_length(remove_ids) > 100 THEN
            PERFORM shop.reject(400);
        END IF;
        IF EXISTS (
            SELECT FROM jsonb_array_elements(remove_ids) AS r(value)
            WHERE jsonb_typeof(r.value) <> 'string'
               OR (r.value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        ) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_channel_products_body(jsonb) FROM PUBLIC;

-- Validate query parameters for list endpoints
-- Supports limit, offset, q, order, and various filter arrays
CREATE FUNCTION shop.p16_validate_list_params(params jsonb, allowed_filters text[])
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    limit_val integer;
    offset_val integer;
    filter_key text;
BEGIN
    IF jsonb_typeof(params) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check all keys are allowed
    FOR filter_key IN SELECT jsonb_object_keys(params) LOOP
        IF filter_key NOT IN ('limit', 'offset', 'q', 'order')
           AND filter_key NOT LIKE '%[]'
           AND NOT (filter_key = ANY(allowed_filters)) THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    -- limit validation: 0-1000
    IF params ? 'limit' THEN
        IF jsonb_typeof(params->'limit') <> 'string'
           OR (params->>'limit') COLLATE "C" !~ '^[0-9]{1,7}$' THEN
            PERFORM shop.reject(400);
        END IF;
        limit_val := (params->>'limit')::integer;
        IF limit_val > 1000 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- offset validation: 0-1000000
    IF params ? 'offset' THEN
        IF jsonb_typeof(params->'offset') <> 'string'
           OR (params->>'offset') COLLATE "C" !~ '^[0-9]{1,7}$' THEN
            PERFORM shop.reject(400);
        END IF;
        offset_val := (params->>'offset')::integer;
        IF offset_val > 1000000 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- q (search term) must be string if present
    IF params ? 'q' THEN
        IF jsonb_typeof(params->'q') <> 'string'
           OR octet_length(params->>'q') > 256 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- order must be string if present
    IF params ? 'order' THEN
        IF jsonb_typeof(params->'order') <> 'string'
           OR octet_length(params->>'order') > 64 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_list_params(jsonb, text[]) FROM PUBLIC;

-- Validate idempotency key format
CREATE FUNCTION shop.p16_validate_idempotency_key(key text)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF key IS NULL OR octet_length(key) = 0 OR octet_length(key) > 256 THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_idempotency_key(text) FROM PUBLIC;

-- Validate customer group IDs exist for the tenant
-- Used when validating price list audience rules
CREATE FUNCTION shop.p16_validate_customer_groups(tenant text, group_ids jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    missing_count integer;
BEGIN
    IF jsonb_typeof(group_ids) <> 'array' OR jsonb_array_length(group_ids) = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check each group ID exists for the tenant
    SELECT count(*) INTO missing_count
    FROM jsonb_array_elements_text(group_ids) AS g(id)
    WHERE NOT EXISTS (
        SELECT FROM public.customer_group cg
        WHERE cg.id = shop.pid(tenant, g.id)
          AND cg.metadata->>'tenant' = tenant
          AND cg.deleted_at IS NULL
    );

    IF missing_count > 0 THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_customer_groups(text, jsonb) FROM PUBLIC;

-- Validate region ID exists for the tenant
CREATE FUNCTION shop.p16_validate_region_exists(tenant text, region_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.region r
        WHERE r.id = shop.pid(tenant, region_id)
          AND r.metadata->>'tenant' = tenant
          AND r.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_region_exists(text, text) FROM PUBLIC;

-- Validate tax region ID exists for the tenant
CREATE FUNCTION shop.p16_validate_tax_region_exists(tenant text, region_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.tax_region tr
        WHERE tr.id = shop.pid(tenant, region_id)
          AND tr.metadata->>'tenant' = tenant
          AND tr.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_tax_region_exists(text, text) FROM PUBLIC;

-- Validate variant ID exists for the tenant
CREATE FUNCTION shop.p16_validate_variant_exists(tenant text, variant_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.product_variant pv
        JOIN public.product p ON p.id = pv.product_id AND p.deleted_at IS NULL
        WHERE pv.id = shop.pid(tenant, variant_id)
          AND p.metadata->>'tenant' = tenant
          AND pv.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_variant_exists(text, text) FROM PUBLIC;

-- Validate product ID exists for the tenant
CREATE FUNCTION shop.p16_validate_product_exists(tenant text, product_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.product p
        WHERE p.id = shop.pid(tenant, product_id)
          AND p.metadata->>'tenant' = tenant
          AND p.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_product_exists(text, text) FROM PUBLIC;

-- Validate sales channel ID exists for the tenant and is not deleted
CREATE FUNCTION shop.p16_validate_sales_channel_exists(tenant text, channel_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.sales_channel sc
        WHERE sc.id = shop.pid(tenant, channel_id)
          AND sc.metadata->>'tenant' = tenant
          AND sc.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_sales_channel_exists(text, text) FROM PUBLIC;

-- Check if a sales channel is the default for any store in the tenant
-- Returns true if it is the default, used for delete protection
CREATE FUNCTION shop.p16_is_default_sales_channel(tenant text, channel_id text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.store s
        WHERE s.metadata->>'tenant' = tenant
          AND s.deleted_at IS NULL
          AND s.default_sales_channel_id = shop.pid(tenant, channel_id)
    );
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_is_default_sales_channel(text, text) FROM PUBLIC;

-- Validate stock location ID exists for the tenant
CREATE FUNCTION shop.p16_validate_stock_location_exists(tenant text, location_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.stock_location sl
        WHERE sl.id = shop.pid(tenant, location_id)
          AND sl.metadata->>'tenant' = tenant
          AND sl.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_stock_location_exists(text, text) FROM PUBLIC;

-- Validate publishable API key ID exists for the tenant
CREATE FUNCTION shop.p16_validate_publishable_key_exists(tenant text, key_id text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.api_key ak
        WHERE ak.id = shop.pid(tenant, key_id)
          AND ak.type = 'publishable'
          AND ak.deleted_at IS NULL
          AND ak.revoked_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_validate_publishable_key_exists(text, text) FROM PUBLIC;
