-- P05 Product Validation Layer
-- Request validation and error contracts for product CRUD, variants, import/export, SKU search
-- Ground truth: Medusa 2.25.6 integration tests at /tmp/medusa-ref/integration-tests/http/__tests__/product/

-- ============================================================================
-- Product Status Validation
-- ============================================================================
-- Medusa rejects status:null with 400 invalid_data
-- Valid statuses: draft, proposed, published, rejected
CREATE FUNCTION shop.p05_validate_status(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body ? 'status' AND jsonb_typeof(body->'status') IS DISTINCT FROM 'string' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''status'' must be a string');
    END IF;
    IF body ? 'status' AND (body->>'status') NOT IN ('draft','proposed','published','rejected') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''status'' must be one of: draft, proposed, published, rejected');
    END IF;
END;
$$;

-- ============================================================================
-- Product Handle Uniqueness Check
-- ============================================================================
-- Medusa returns error when creating product with duplicate handle (not soft-deleted)
CREATE FUNCTION shop.p05_check_handle_unique(t text, handle text, exclude_id text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE existing_count integer;
BEGIN
    SELECT count(*) INTO existing_count FROM public.product p
    WHERE p.metadata->>'tenant' = t AND p.handle = handle
      AND p.deleted_at IS NULL
      AND (exclude_id IS NULL OR p.id <> exclude_id);
    IF existing_count > 0 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Product with handle: ' || handle || ', already exists.');
    END IF;
END;
$$;

-- ============================================================================
-- Variant SKU/Barcode/UPC/EAN Uniqueness Within Tenant
-- ============================================================================
-- Medusa allows reuse across tenants but enforces uniqueness within tenant
CREATE FUNCTION shop.p05_check_variant_codes_unique(t text, sku text DEFAULT NULL, ean text DEFAULT NULL, upc text DEFAULT NULL, barcode text DEFAULT NULL, exclude_variant_id text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE conflict_found boolean := false;
BEGIN
    -- Check SKU uniqueness within tenant
    IF sku IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.product_variant v
            JOIN public.product p ON p.id = v.product_id
            WHERE p.metadata->>'tenant' = t AND v.deleted_at IS NULL
              AND coalesce(v.metadata->>'sku', v.sku) = sku
              AND (exclude_variant_id IS NULL OR v.id <> exclude_variant_id)
        ) INTO conflict_found;
        IF conflict_found THEN
            PERFORM shop.api_error(409, 'duplicate_key', 'Variant with SKU: ' || sku || ', already exists in this tenant.');
        END IF;
    END IF;

    -- EAN uniqueness (Medusa does not enforce globally, but we check within tenant for consistency)
    IF ean IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.product_variant v
            JOIN public.product p ON p.id = v.product_id
            WHERE p.metadata->>'tenant' = t AND v.deleted_at IS NULL
              AND v.ean = ean
              AND (exclude_variant_id IS NULL OR v.id <> exclude_variant_id)
        ) INTO conflict_found;
        IF conflict_found THEN
            PERFORM shop.api_error(409, 'duplicate_key', 'Variant with EAN: ' || ean || ', already exists in this tenant.');
        END IF;
    END IF;

    -- UPC uniqueness
    IF upc IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.product_variant v
            JOIN public.product p ON p.id = v.product_id
            WHERE p.metadata->>'tenant' = t AND v.deleted_at IS NULL
              AND v.upc = upc
              AND (exclude_variant_id IS NULL OR v.id <> exclude_variant_id)
        ) INTO conflict_found;
        IF conflict_found THEN
            PERFORM shop.api_error(409, 'duplicate_key', 'Variant with UPC: ' || upc || ', already exists in this tenant.');
        END IF;
    END IF;

    -- Barcode uniqueness
    IF barcode IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.product_variant v
            JOIN public.product p ON p.id = v.product_id
            WHERE p.metadata->>'tenant' = t AND v.deleted_at IS NULL
              AND v.barcode = barcode
              AND (exclude_variant_id IS NULL OR v.id <> exclude_variant_id)
        ) INTO conflict_found;
        IF conflict_found THEN
            PERFORM shop.api_error(409, 'duplicate_key', 'Variant with barcode: ' || barcode || ', already exists in this tenant.');
        END IF;
    END IF;
END;
$$;

-- ============================================================================
-- Inventory Item Existence Check
-- ============================================================================
-- Medusa returns 400 when linking to non-existent inventory item
-- Error: "Inventory Items with ids: X was not found"
CREATE FUNCTION shop.p05_check_inventory_items_exist(t text, item_ids text[]) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE missing_ids text[];
BEGIN
    SELECT array_agg(input_id) INTO missing_ids
    FROM unnest(item_ids) input_id
    LEFT JOIN public.inventory_item i ON i.id = input_id AND i.deleted_at IS NULL
    WHERE i.id IS NULL;

    IF missing_ids IS NOT NULL AND cardinality(missing_ids) > 0 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Inventory Items with ids: ' || array_to_string(missing_ids, ', ') || ' was not found');
    END IF;
END;
$$;

-- ============================================================================
-- Duplicate Inventory Items Detection
-- ============================================================================
-- Medusa returns 400 when same inventory_item_id appears multiple times in variant's inventory_items array
-- Error: "Cannot associate duplicate inventory items to variant(s) <variant_id>"
CREATE FUNCTION shop.p05_check_duplicate_inventory_items(variant_body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    inventory_items jsonb;
    duplicate_found boolean;
BEGIN
    IF NOT (variant_body ? 'inventory_items') THEN RETURN; END IF;
    inventory_items := variant_body->'inventory_items';
    IF jsonb_typeof(inventory_items) IS DISTINCT FROM 'array' THEN RETURN; END IF;

    SELECT EXISTS (
        SELECT 1 FROM jsonb_array_elements(inventory_items) elem
        GROUP BY elem->>'inventory_item_id'
        HAVING count(*) > 1
    ) INTO duplicate_found;

    IF duplicate_found THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Cannot associate duplicate inventory items to variant(s)');
    END IF;
END;
$$;

-- ============================================================================
-- Required Fields Validation for Inventory Item Links
-- ============================================================================
-- Medusa returns 400 with specific field names when required fields are missing
-- POST /admin/products/:id/variants/:variant_id/inventory-items
-- Error: "Invalid request: Field 'required_quantity' is required; Field 'inventory_item_id' is required"
CREATE FUNCTION shop.p05_validate_inventory_item_link(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE missing_fields text[] := ARRAY[]::text[];
BEGIN
    IF NOT (body ? 'required_quantity') OR jsonb_typeof(body->'required_quantity') IS NULL THEN
        missing_fields := array_append(missing_fields, 'required_quantity');
    END IF;
    IF NOT (body ? 'inventory_item_id') OR jsonb_typeof(body->'inventory_item_id') IS NULL THEN
        missing_fields := array_append(missing_fields, 'inventory_item_id');
    END IF;

    IF cardinality(missing_fields) > 0 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''' || array_to_string(missing_fields, ''' is required; Field ''') || ''' is required');
    END IF;

    -- Validate required_quantity is numeric and positive
    IF body ? 'required_quantity' THEN
        IF jsonb_typeof(body->'required_quantity') NOT IN ('number', 'string') THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''required_quantity'' must be a number');
        END IF;
        -- Allow fractional quantities (0.25 is valid per Medusa tests)
        IF (body->>'required_quantity')::numeric <= 0 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''required_quantity'' must be greater than 0');
        END IF;
    END IF;
END;
$$;

-- ============================================================================
-- Product Create Body Validation
-- ============================================================================
-- Validates required fields for POST /admin/products
CREATE FUNCTION shop.p05_validate_product_create(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- Title is required
    IF NOT (body ? 'title') OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR octet_length(body->>'title') NOT BETWEEN 1 AND 256 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''title'' is required and must be a non-empty string');
    END IF;

    -- Validate shipping_profile_id if present
    IF body ? 'shipping_profile_id' THEN
        IF jsonb_typeof(body->'shipping_profile_id') IS DISTINCT FROM 'string'
           OR body->>'shipping_profile_id' = '' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''shipping_profile_id'' must be a non-empty string');
        END IF;
    END IF;

    -- Validate variants array if present
    IF body ? 'variants' THEN
        IF jsonb_typeof(body->'variants') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''variants'' must be an array');
        END IF;
        IF jsonb_array_length(body->'variants') > 100 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''variants'' cannot exceed 100 items');
        END IF;
    END IF;

    -- Validate images array if present
    IF body ? 'images' THEN
        IF jsonb_typeof(body->'images') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''images'' must be an array');
        END IF;
        IF jsonb_array_length(body->'images') > 32 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''images'' cannot exceed 32 items');
        END IF;
    END IF;

    -- Validate tags array if present
    IF body ? 'tags' THEN
        IF jsonb_typeof(body->'tags') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''tags'' must be an array');
        END IF;
    END IF;

    -- Validate metadata if present
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''metadata'' must be an object');
    END IF;

    -- Call status validation
    PERFORM shop.p05_validate_status(body);
END;
$$;

-- ============================================================================
-- Variant Create Body Validation
-- ============================================================================
-- Validates required fields for POST /admin/products/:id/variants
CREATE FUNCTION shop.p05_validate_variant_create(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- Title is required for variant creation
    IF NOT (body ? 'title') OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR octet_length(body->>'title') NOT BETWEEN 1 AND 256 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''title'' is required and must be a non-empty string');
    END IF;

    -- Validate prices array if present
    IF body ? 'prices' THEN
        IF jsonb_typeof(body->'prices') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''prices'' must be an array');
        END IF;
        IF jsonb_array_length(body->'prices') = 0 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''prices'' must contain at least one price');
        END IF;
        IF jsonb_array_length(body->'prices') > 50 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''prices'' cannot exceed 50 items');
        END IF;

        -- Validate each price entry
        FOR i IN 0..jsonb_array_length(body->'prices') - 1 LOOP
            DECLARE price_entry jsonb := body->'prices'->i;
            BEGIN
                IF NOT (price_entry ? 'currency_code') OR jsonb_typeof(price_entry->'currency_code') IS DISTINCT FROM 'string' THEN
                    PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Price at index ' || i || ' must have currency_code');
                END IF;
                IF NOT (price_entry ? 'amount') OR jsonb_typeof(price_entry->'amount') NOT IN ('number', 'string') THEN
                    PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Price at index ' || i || ' must have amount');
                END IF;
                IF (price_entry->>'amount')::numeric < 0 THEN
                    PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Price at index ' || i || ' amount must be non-negative');
                END IF;
            END;
        END LOOP;
    END IF;

    -- Validate options object if present
    IF body ? 'options' AND jsonb_typeof(body->'options') IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''options'' must be an object');
    END IF;

    -- Validate manage_inventory type
    IF body ? 'manage_inventory' AND jsonb_typeof(body->'manage_inventory') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''manage_inventory'' must be a boolean');
    END IF;

    -- Validate allow_backorder type
    IF body ? 'allow_backorder' AND jsonb_typeof(body->'allow_backorder') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''allow_backorder'' must be a boolean');
    END IF;

    -- Validate SKU format if present
    IF body ? 'sku' AND (octet_length(body->>'sku') > 128 OR body->>'sku' = '') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''sku'' must be between 1 and 128 characters');
    END IF;

    -- Validate barcode/ean/upc length if present
    IF body ? 'barcode' AND octet_length(body->>'barcode') > 128 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''barcode'' cannot exceed 128 characters');
    END IF;
    IF body ? 'ean' AND octet_length(body->>'ean') > 128 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''ean'' cannot exceed 128 characters');
    END IF;
    IF body ? 'upc' AND octet_length(body->>'upc') > 128 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''upc'' cannot exceed 128 characters');
    END IF;

    -- Validate inventory_items array if present
    IF body ? 'inventory_items' THEN
        IF jsonb_typeof(body->'inventory_items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''inventory_items'' must be an array');
        END IF;
        -- Check for duplicate inventory items
        PERFORM shop.p05_check_duplicate_inventory_items(body);
    END IF;
END;
$$;

-- ============================================================================
-- Product Update Body Validation
-- ============================================================================
-- Validates fields for POST /admin/products/:id
CREATE FUNCTION shop.p05_validate_product_update(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- Validate title if present
    IF body ? 'title' AND (jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR octet_length(body->>'title') NOT BETWEEN 1 AND 256) THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''title'' must be a non-empty string up to 256 characters');
    END IF;

    -- Validate description if present
    IF body ? 'description' AND jsonb_typeof(body->'description') IS DISTINCT FROM 'string' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''description'' must be a string');
    END IF;

    -- Validate handle if present
    IF body ? 'handle' AND (octet_length(body->>'handle') NOT BETWEEN 1 AND 256
       OR body->>'handle' !~ '^[a-z0-9][a-z0-9_-]*$') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''handle'' must be a valid slug');
    END IF;

    -- Validate weight/dimensions if present (must be numeric or null)
    IF body ? 'weight' AND jsonb_typeof(body->'weight') NOT IN ('number', 'null') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''weight'' must be a number or null');
    END IF;
    IF body ? 'length' AND jsonb_typeof(body->'length') NOT IN ('number', 'null') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''length'' must be a number or null');
    END IF;
    IF body ? 'width' AND jsonb_typeof(body->'width') NOT IN ('number', 'null') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''width'' must be a number or null');
    END IF;
    IF body ? 'height' AND jsonb_typeof(body->'height') NOT IN ('number', 'null') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''height'' must be a number or null');
    END IF;

    -- Validate discountable if present
    IF body ? 'discountable' AND jsonb_typeof(body->'discountable') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''discountable'' must be a boolean');
    END IF;

    -- Validate is_giftcard if present
    IF body ? 'is_giftcard' AND jsonb_typeof(body->'is_giftcard') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''is_giftcard'' must be a boolean');
    END IF;

    -- Validate categories array if present
    IF body ? 'categories' AND jsonb_typeof(body->'categories') IS DISTINCT FROM 'array' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''categories'' must be an array');
    END IF;

    -- Validate sales_channels array if present
    IF body ? 'sales_channels' AND jsonb_typeof(body->'sales_channels') IS DISTINCT FROM 'array' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''sales_channels'' must be an array');
    END IF;

    -- Call status validation
    PERFORM shop.p05_validate_status(body);
END;
$$;

-- ============================================================================
-- Batch Operation Validation
-- ============================================================================
-- Validates POST /admin/products/batch body structure
CREATE FUNCTION shop.p05_validate_product_batch(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    create_count integer := 0;
    update_count integer := 0;
    delete_count integer := 0;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Body must be an object');
    END IF;

    -- Validate create array
    IF body ? 'create' THEN
        IF jsonb_typeof(body->'create') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''create'' must be an array');
        END IF;
        create_count := jsonb_array_length(body->'create');
        IF create_count > 100 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''create'' cannot exceed 100 items');
        END IF;
    END IF;

    -- Validate update array
    IF body ? 'update' THEN
        IF jsonb_typeof(body->'update') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''update'' must be an array');
        END IF;
        update_count := jsonb_array_length(body->'update');
        IF update_count > 100 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''update'' cannot exceed 100 items');
        END IF;
    END IF;

    -- Validate delete array
    IF body ? 'delete' THEN
        IF jsonb_typeof(body->'delete') IS DISTINCT FROM 'array' THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''delete'' must be an array');
        END IF;
        delete_count := jsonb_array_length(body->'delete');
        IF delete_count > 100 THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''delete'' cannot exceed 100 items');
        END IF;
    END IF;

    -- At least one operation must be present
    IF create_count + update_count + delete_count = 0 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: At least one of create, update, or delete must be provided');
    END IF;
END;
$$;

-- ============================================================================
-- Import File Validation
-- ============================================================================
-- Validates CSV import file metadata for POST /admin/products/imports
CREATE FUNCTION shop.p05_validate_import_file(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- file_key is required
    IF NOT (body ? 'file_key') OR jsonb_typeof(body->'file_key') IS DISTINCT FROM 'string'
       OR body->>'file_key' = '' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''file_key'' is required and must be a non-empty string');
    END IF;

    -- originalname is required
    IF NOT (body ? 'originalname') OR jsonb_typeof(body->'originalname') IS DISTINCT FROM 'string'
       OR body->>'originalname' = '' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''originalname'' is required');
    END IF;

    -- extension must be .csv
    IF NOT (body ? 'extension') OR body->>'extension' <> '.csv' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''extension'' must be .csv');
    END IF;

    -- mime_type must be text/csv
    IF body ? 'mime_type' AND body->>'mime_type' <> 'text/csv' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''mime_type'' must be text/csv');
    END IF;

    -- size must be positive number
    IF body ? 'size' AND (jsonb_typeof(body->'size') NOT IN ('number', 'string')
       OR (body->>'size')::numeric <= 0) THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''size'' must be a positive number');
    END IF;
END;
$$;

-- ============================================================================
-- Export Filter Validation
-- ============================================================================
-- Validates POST /admin/products/export body
CREATE FUNCTION shop.p05_validate_export_request(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- Validate format if present
    IF body ? 'format' AND body->>'format' NOT IN ('csv', 'json') THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''format'' must be csv or json');
    END IF;

    -- Validate fields array if present
    IF body ? 'fields' AND jsonb_typeof(body->'fields') IS DISTINCT FROM 'array' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''fields'' must be an array');
    END IF;

    -- Validate filter object if present
    IF body ? 'filter' AND jsonb_typeof(body->'filter') IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''filter'' must be an object');
    END IF;

    -- Validate batch_size if present
    IF body ? 'batch_size' AND (jsonb_typeof(body->'batch_size') NOT IN ('number', 'string')
       OR (body->>'batch_size')::integer NOT BETWEEN 1 AND 1000) THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''batch_size'' must be between 1 and 1000');
    END IF;
END;
$$;

-- ============================================================================
-- Idempotency Key Validation
-- ============================================================================
-- Validates idempotency key format for replay protection
CREATE FUNCTION shop.p05_validate_idempotency_key(key text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF key IS NULL OR key = '' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Idempotency-Key header is required');
    END IF;
    IF octet_length(key) > 256 THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Idempotency-Key cannot exceed 256 characters');
    END IF;
    -- Allow alphanumeric, hyphens, underscores (common in UUIDs and generated keys)
    IF key COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,256}$' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Idempotency-Key contains invalid characters');
    END IF;
END;
$$;

-- ============================================================================
-- Cross-Tenant Access Validation
-- ============================================================================
-- Ensures resource belongs to requesting tenant
CREATE FUNCTION shop.p05_check_tenant_ownership(t text, resource_id text, table_name text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE owned boolean;
BEGIN
    EXECUTE format('SELECT EXISTS(SELECT 1 FROM public.%I WHERE id = $1 AND metadata->>''tenant'' = $2 AND deleted_at IS NULL)', table_name)
    USING resource_id, t INTO owned;

    IF NOT owned THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

-- ============================================================================
-- Option Rank Validation
-- ============================================================================
-- Medusa returns 400 when ranking unlinked options
-- Error: "Cannot rank product options that aren't linked to the product: [option_id]"
CREATE FUNCTION shop.p05_validate_option_ranks(t text, product_key text, ranks jsonb) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE option_id text;
DECLARE linked boolean;
BEGIN
    IF jsonb_typeof(ranks) IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: Field ''ranks'' must be an object');
    END IF;

    FOR option_id IN SELECT key FROM jsonb_each(ranks) LOOP
        SELECT EXISTS (
            SELECT 1 FROM public.product_product_option l
            JOIN public.product p ON p.id = l.product_id
            WHERE p.metadata->>'tenant' = t AND p.metadata->>'external_id' = product_key
              AND l.product_option_id = option_id AND l.deleted_at IS NULL
        ) INTO linked;

        IF NOT linked THEN
            PERFORM shop.api_error(400, 'invalid_data', 'Cannot rank product options that aren''t linked to the product: [' || option_id || ']');
        END IF;
    END LOOP;
END;
$$;

-- Grant execution to the commerce role
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA shop TO PUBLIC;
