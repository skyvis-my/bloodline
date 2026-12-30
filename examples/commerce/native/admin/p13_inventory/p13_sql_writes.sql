-- P13 Inventory Items, Levels, Exports and Reservations - Write Path Enhancements
-- This file augments the existing catalog/inventory.sql, catalog/levels.sql and catalog/imports.sql
-- with enhanced export capabilities identified in the native audit as MISSING/PARTIAL.
--
-- Missing behaviors from 02-native-audit.md:
-- 1. Per-location CSV columns in inventory export
-- 2. Variant barcode/ean/upc columns in inventory export
-- 3. Fan-out to one row per linked variant in inventory export
-- 4. Location filter in inventory export
-- 5. Notification on export completion
--
-- All identifiers prefixed with p13_ to avoid collisions with other lanes.

-- Helper: resolve tenant location external ID for display in export headers
CREATE FUNCTION shop.p13_export_location_name(t text, location_id text) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL THEN 'main'
                ELSE coalesce(s.metadata->>'external_id', s.id) END
    FROM public.stock_location s
    WHERE s.id = location_id AND s.deleted_at IS NULL
$$;

-- Build per-location column headers for CSV export
-- Returns array of column names like ["Location [Location 1] Stocked Quantity", ...]
CREATE FUNCTION shop.p13_export_location_columns(t text) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result text[] := ARRAY[]::text[];
    loc record;
BEGIN
    FOR loc IN
        SELECT s.id, shop.p13_export_location_name(t, s.id) AS name
        FROM public.stock_location s
        WHERE (s.metadata->>'tenant' = t OR (s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL))
          AND s.deleted_at IS NULL
        ORDER BY s.id COLLATE "C"
    LOOP
        result := array_append(result, 'Location [' || loc.name || '] Stocked Quantity');
        result := array_append(result, 'Location [' || loc.name || '] Reserved Quantity');
        result := array_append(result, 'Location [' || loc.name || '] Available Quantity');
    END LOOP;
    RETURN result;
END
$$;

-- Build inventory export row with per-location breakdown and optional variant fan-out
-- Returns JSONB array of rows, each row being an object with all columns
CREATE FUNCTION shop.p13_export_inventory_rows(
    t text,
    item_ids text[],
    location_filter text,
    include_variants boolean
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]'::jsonb;
    row jsonb;
    loc_cols text[];
    loc_id text;
    loc_name text;
    stocked numeric;
    reserved numeric;
    available numeric;
    item_record record;
    variant_record record;
    base_row jsonb;
BEGIN
    -- Get location columns for this tenant
    loc_cols := shop.p13_export_location_columns(t);

    -- Iterate over matching inventory items
    FOR item_record IN
        SELECT i.id AS physical_id, owned.external_id, i.title, i.sku
        FROM shop.catalog_inventory_items(t, NULL) owned
        JOIN public.inventory_item i ON i.id = owned.physical_id AND i.deleted_at IS NULL
        WHERE (item_ids IS NULL OR owned.external_id = ANY(item_ids))
          AND (location_filter IS NULL OR EXISTS (
              SELECT FROM public.inventory_level l
              JOIN public.stock_location s ON s.id = l.location_id AND s.deleted_at IS NULL
              WHERE l.inventory_item_id = i.id AND l.deleted_at IS NULL
                AND ((s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL) OR s.metadata->>'tenant' = t)
                AND shop.p13_export_location_name(t, s.id) = location_filter
          ))
        ORDER BY owned.external_id COLLATE "C"
    LOOP
        -- Base row without variant info
        base_row := jsonb_build_object(
            'Item Id', item_record.external_id,
            'Item Sku', substr(item_record.sku, length(shop.pid(t, '')) + 1),
            'Item Title', item_record.title,
            'Item Stocked Quantity', (
                SELECT coalesce(sum(l.stocked_quantity), 0)
                FROM public.inventory_level l
                WHERE l.inventory_item_id = item_record.physical_id AND l.deleted_at IS NULL
            ),
            'Item Reserved Quantity', (
                SELECT coalesce(sum(l.reserved_quantity), 0)
                FROM public.inventory_level l
                WHERE l.inventory_item_id = item_record.physical_id AND l.deleted_at IS NULL
            )
        );

        IF include_variants THEN
            -- Fan out to one row per linked variant
            FOR variant_record IN
                SELECT pv.id AS variant_id, pv.title AS variant_title,
                       pv.barcode, pv.ean, pv.upc
                FROM public.product_variant pv
                JOIN public.product_variant_inventory_item pvi ON pvi.variant_id = pv.id
                    AND pvi.inventory_item_id = item_record.physical_id
                    AND pvi.deleted_at IS NULL
                JOIN public.product p ON p.id = pv.product_id AND p.deleted_at IS NULL
                WHERE pv.deleted_at IS NULL
                ORDER BY pv.id COLLATE "C"
            LOOP
                row := base_row || jsonb_build_object(
                    'Variant Id', variant_record.variant_id,
                    'Variant Title', variant_record.variant_title,
                    'Variant Barcode', variant_record.barcode,
                    'Variant Ean', variant_record.ean,
                    'Variant Upc', variant_record.upc
                );

                -- Add per-location columns
                FOR loc_id, loc_name IN
                    SELECT s.id, shop.p13_export_location_name(t, s.id)
                    FROM public.stock_location s
                    WHERE (s.metadata->>'tenant' = t OR (s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL))
                      AND s.deleted_at IS NULL
                    ORDER BY s.id COLLATE "C"
                LOOP
                    SELECT coalesce(l.stocked_quantity, 0), coalesce(l.reserved_quantity, 0),
                           coalesce(l.stocked_quantity - l.reserved_quantity, 0)
                    INTO stocked, reserved, available
                    FROM public.inventory_level l
                    WHERE l.inventory_item_id = item_record.physical_id
                      AND l.location_id = loc_id
                      AND l.deleted_at IS NULL;

                    row := row || jsonb_build_object(
                        'Location [' || loc_name || '] Stocked Quantity', coalesce(stocked, 0),
                        'Location [' || loc_name || '] Reserved Quantity', coalesce(reserved, 0),
                        'Location [' || loc_name || '] Available Quantity', coalesce(available, 0)
                    );
                END LOOP;

                result := result || jsonb_build_array(row);
            END LOOP;

            -- If no variants linked, still emit base row with location columns
            IF NOT FOUND THEN
                row := base_row || jsonb_build_object(
                    'Variant Id', NULL,
                    'Variant Title', NULL,
                    'Variant Barcode', NULL,
                    'Variant Ean', NULL,
                    'Variant Upc', NULL
                );

                FOR loc_id, loc_name IN
                    SELECT s.id, shop.p13_export_location_name(t, s.id)
                    FROM public.stock_location s
                    WHERE (s.metadata->>'tenant' = t OR (s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL))
                      AND s.deleted_at IS NULL
                    ORDER BY s.id COLLATE "C"
                LOOP
                    SELECT coalesce(l.stocked_quantity, 0), coalesce(l.reserved_quantity, 0),
                           coalesce(l.stocked_quantity - l.reserved_quantity, 0)
                    INTO stocked, reserved, available
                    FROM public.inventory_level l
                    WHERE l.inventory_item_id = item_record.physical_id
                      AND l.location_id = loc_id
                      AND l.deleted_at IS NULL;

                    row := row || jsonb_build_object(
                        'Location [' || loc_name || '] Stocked Quantity', coalesce(stocked, 0),
                        'Location [' || loc_name || '] Reserved Quantity', coalesce(reserved, 0),
                        'Location [' || loc_name || '] Available Quantity', coalesce(available, 0)
                    );
                END LOOP;

                result := result || jsonb_build_array(row);
            END IF;
        ELSE
            -- No variant fan-out: one row per item with location columns
            row := base_row;

            FOR loc_id, loc_name IN
                SELECT s.id, shop.p13_export_location_name(t, s.id)
                FROM public.stock_location s
                WHERE (s.metadata->>'tenant' = t OR (s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL))
                  AND s.deleted_at IS NULL
                ORDER BY s.id COLLATE "C"
            LOOP
                SELECT coalesce(l.stocked_quantity, 0), coalesce(l.reserved_quantity, 0),
                       coalesce(l.stocked_quantity - l.reserved_quantity, 0)
                INTO stocked, reserved, available
                FROM public.inventory_level l
                WHERE l.inventory_item_id = item_record.physical_id
                  AND l.location_id = loc_id
                  AND l.deleted_at IS NULL;

                row := row || jsonb_build_object(
                    'Location [' || loc_name || '] Stocked Quantity', coalesce(stocked, 0),
                    'Location [' || loc_name || '] Reserved Quantity', coalesce(reserved, 0),
                    'Location [' || loc_name || '] Available Quantity', coalesce(available, 0)
                );
            END LOOP;

            result := result || jsonb_build_array(row);
        END IF;
    END LOOP;

    RETURN result;
END
$$;

-- Enhanced inventory export with location filter support and variant fan-out
-- This replaces the basic catalog_export for inventory when enhanced features are needed
CREATE FUNCTION shop.p13_enhanced_inventory_export(
    t text,
    who text,
    body jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    export_format text := coalesce(body->>'format', 'csv');
    filters jsonb := coalesce(body->'filter', '{}');
    query_params jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}');
    item_ids text[];
    location_filter text;
    include_variants boolean := false;
    page_size integer := 200;
    rows jsonb;
    content text;
    row_count integer;
    export_key text := shop.uid('exp_');
    media text := CASE export_format WHEN 'csv' THEN 'text/csv' ELSE 'application/json' END;
    headers text[];
    csv_header text;
    csv_rows text;
    created_epoch bigint;
    details jsonb;
BEGIN
    -- Validate input
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['fields', 'filter', 'batch_size', 'format'] <> '{}'
       OR export_format NOT IN ('csv', 'json') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Extract filters
    IF filters ? 'id' THEN
        IF jsonb_typeof(filters->'id') <> 'string' THEN PERFORM shop.reject(400); END IF;
        item_ids := ARRAY[filters->>'id'];
    END IF;

    -- Support location filter from query params (Medusa-style: ?location_levels[location_id]=X)
    IF query_params ? 'location_levels[location_id]' THEN
        IF jsonb_typeof(query_params->'location_levels[location_id]') <> 'string' THEN PERFORM shop.reject(400); END IF;
        location_filter := query_params->>'location_levels[location_id]';
    END IF;

    -- Check if variant fields are requested (indicates fan-out needed)
    IF query_params ? 'fields' THEN
        IF position('variant' in lower(query_params->>'fields')) > 0 THEN
            include_variants := true;
        END IF;
    END IF;

    IF body ? 'batch_size' THEN
        IF jsonb_typeof(body->'batch_size') <> 'number' THEN PERFORM shop.reject(400); END IF;
        page_size := (body->>'batch_size')::integer;
        IF page_size NOT BETWEEN 1 AND 1000 THEN PERFORM shop.reject(400); END IF;
    END IF;

    -- Generate rows with location breakdown and optional variant fan-out
    rows := shop.p13_export_inventory_rows(t, item_ids, location_filter, include_variants);
    row_count := jsonb_array_length(rows);

    IF row_count > page_size THEN PERFORM shop.reject(409); END IF;

    -- Build CSV or JSON content
    IF export_format = 'csv' THEN
        -- Build header row
        IF include_variants THEN
            headers := ARRAY['Item Id', 'Item Sku', 'Item Title', 'Item Stocked Quantity', 'Item Reserved Quantity',
                            'Variant Id', 'Variant Title', 'Variant Barcode', 'Variant Ean', 'Variant Upc'];
        ELSE
            headers := ARRAY['Item Id', 'Item Sku', 'Item Title', 'Item Stocked Quantity', 'Item Reserved Quantity'];
        END IF;

        -- Append location columns
        headers := headers || shop.p13_export_location_columns(t);

        -- Convert header array to CSV
        csv_header := shop.catalog_export_csv(headers);

        -- Convert data rows to CSV
        IF row_count > 0 THEN
            csv_rows := (
                SELECT string_agg(
                    shop.catalog_export_csv(ARRAY(
                        SELECT row_obj->>col
                        FROM unnest(headers) WITH ORDINALITY AS h(col, pos)
                        ORDER BY pos
                    )),
                    E'\n'
                )
                FROM jsonb_array_elements(rows) AS row_obj
            );
            content := csv_header || E'\n' || csv_rows;
        ELSE
            content := csv_header;
        END IF;
    ELSE
        -- JSON format
        content := rows::text;
    END IF;

    IF octet_length(content) > 65536 THEN PERFORM shop.reject(409); END IF;

    -- Store artifact
    PERFORM shop.api_post_uploads(t, who, '', '', '', jsonb_build_object(
        'id', export_key, 'name', 'inventory.' || export_format, 'media_type', media, 'content', content));

    -- Create workflow execution record
    details := jsonb_build_object('id', export_key, 'resource', 'inventory', 'subject', who,
        'format', export_format, 'filter', filters, 'batch_size', page_size,
        'row_count', row_count, 'bytes', octet_length(content), 'artifact_id', export_key,
        'location_filter', location_filter, 'include_variants', include_variants);

    INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, execution, context, state)
    VALUES (export_key, 'bloodline.catalog.inventory-export', export_key, details,
        jsonb_build_object('tenant', t, 'subject', who), 'done')
    RETURNING extract(epoch FROM created_at AT TIME ZONE 'UTC')::bigint INTO created_epoch;

    -- Create notification record for export completion
    INSERT INTO public.notification (id, "to", channel, template, data, resource_id, resource_type, status)
    VALUES (shop.uid('notif_'), who, 'account', 'admin-ui',
        jsonb_build_object('title', 'Inventory export', 'message', 'Inventory export completed successfully!',
            'file_url', '/admin/uploads/' || export_key, 'transaction_id', export_key),
        export_key, 'inventory-export', 'success');

    RETURN jsonb_build_object('transaction_id', export_key,
        'export', details || jsonb_build_object('created_at', created_epoch));
END
$$;

-- Wire the enhanced export to the HTTP route
-- This overrides the basic api_dataexports_inventory when enhanced features are detected
CREATE FUNCTION shop.p13_api_dataexports_inventory_enhanced(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query_params jsonb := coalesce(nullif(current_setting('shop.query', true), ''), '{}')::jsonb;
BEGIN
    -- Check if enhanced features are requested
    IF query_params ? 'location_levels[location_id]'
       OR (query_params ? 'fields' AND position('variant' in lower(query_params->>'fields')) > 0) THEN
        RETURN shop.p13_enhanced_inventory_export(t, who, body);
    END IF;

    -- Fall back to basic export
    RETURN shop.api_dataexports_inventory(t, who, rid, sub_id, third_id, body);
END
$$;

-- Grant permissions
REVOKE EXECUTE ON FUNCTION shop.p13_export_location_name(text, text),
    shop.p13_export_location_columns(text),
    shop.p13_export_inventory_rows(text, text[], text, boolean),
    shop.p13_enhanced_inventory_export(text, text, jsonb),
    shop.p13_api_dataexports_inventory_enhanced(text, text, text, text, text, jsonb) FROM PUBLIC;

GRANT SELECT ON public.notification TO shop;
GRANT INSERT (id, "to", channel, template, data, resource_id, resource_type, status) ON public.notification TO shop;
