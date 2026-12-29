CREATE FUNCTION shop.catalog_import_cells(line text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT array_agg(
        CASE WHEN left(cell.raw, 1) = '"' THEN replace(substr(cell.raw, 2, length(cell.raw) - 2), '""', '"')
             ELSE regexp_replace(cell.raw, '^[[:space:]]+|[[:space:]]+$', '', 'g') END
        ORDER BY cell.position)
    FROM unnest(regexp_match(line,
        '^("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*)$'
    )) WITH ORDINALITY AS cell(raw, position)
$$;

CREATE FUNCTION shop.catalog_import_stage(t text, who text, body jsonb, import_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    artifact jsonb;
    filename text := regexp_replace(body->>'originalname', '^[[:space:]]+|[[:space:]]+$', '', 'g');
    lines text[];
    header text[];
    line text;
    cells text[];
    product_key text;
    product_title text;
    unit_price text;
    stock text;
    reason text;
    accepted jsonb := '[]';
    invalid jsonb := '[]';
    existing text[] := ARRAY[]::text[];
    seen text[] := ARRAY[]::text[];
    records integer := 0;
    chunks integer;
    import_key text := shop.uid('imp_');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['file_key', 'originalname', 'extension', 'size', 'mime_type'] <> '{}'
       OR jsonb_typeof(body->'file_key') IS DISTINCT FROM 'string'
       OR body->>'file_key' COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR body->>'file_key' IN ('-', '_')
       OR jsonb_typeof(body->'originalname') IS DISTINCT FROM 'string'
       OR octet_length(filename) NOT BETWEEN 1 AND 256
       OR filename ~ '[[:cntrl:]/]' OR strpos(filename, chr(92)) > 0
       OR right(filename, 4) <> '.csv'
       OR body->>'extension' IS DISTINCT FROM 'csv'
       OR body->>'mime_type' IS DISTINCT FROM 'text/csv'
       OR jsonb_typeof(body->'size') IS DISTINCT FROM 'number'
       OR body->>'size' !~ '^[0-9]{1,5}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF (body->>'size')::integer > 65536 THEN PERFORM shop.reject(400); END IF;

    artifact := shop.api_get_uploads_one(t, who, body->>'file_key', '', '', '{}')->'artifact';
    IF artifact->>'name' IS DISTINCT FROM filename
       OR artifact->>'media_type' IS DISTINCT FROM 'text/csv'
       OR artifact->'size' IS DISTINCT FROM body->'size'
       OR octet_length(artifact->>'content') IS DISTINCT FROM (body->>'size')::integer THEN
        PERFORM shop.reject(400);
    END IF;

    lines := string_to_array(replace(artifact->>'content', E'\r\n', E'\n'), E'\n');
    header := shop.catalog_import_cells(lines[1]);
    IF header IS NULL OR NOT header @> ARRAY['id', 'title', 'unit_price', 'stock'] THEN
        PERFORM shop.reject(400);
    END IF;

    FOREACH line IN ARRAY lines[2:] LOOP
        IF line = '' THEN CONTINUE; END IF;
        records := records + 1;
        IF records > 200 THEN PERFORM shop.reject(400); END IF;
        cells := shop.catalog_import_cells(line);
        product_key := cells[array_position(header, 'id')];
        product_title := cells[array_position(header, 'title')];
        unit_price := regexp_replace(cells[array_position(header, 'unit_price')], '^0+(?=[0-9])', '');
        stock := regexp_replace(cells[array_position(header, 'stock')], '^0+(?=[0-9])', '');
        reason := CASE
            WHEN cells IS NULL
                 AND line !~ '^(?:"(?:[^"]|"")*"|[^",]*)(?:,(?:"(?:[^"]|"")*"|[^",]*))*$' THEN 'quote'
            WHEN cells IS NULL THEN 'columns'
            WHEN product_key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN 'id'
            WHEN product_title !~ '[^[:space:]]' OR octet_length(product_title) > 512 THEN 'title'
            WHEN unit_price !~ '^[0-9]{1,9}$' THEN 'unit_price'
            WHEN unit_price::integer > 100000000 THEN 'unit_price'
            WHEN stock !~ '^[0-9]{1,7}$' THEN 'stock'
            WHEN stock::integer > 1000000 THEN 'stock'
            WHEN product_key = ANY(seen) THEN 'duplicate'
        END;
        IF reason IS NOT NULL THEN
            IF import_mode = 'whole' THEN PERFORM shop.reject(400); END IF;
            IF jsonb_array_length(invalid) < 20 THEN
                invalid := invalid || jsonb_build_object('row', records + 1, 'reason', reason);
            END IF;
            CONTINUE;
        END IF;

        seen := array_append(seen, product_key);
        IF EXISTS (SELECT FROM public.product p WHERE p.id = shop.pid(t, product_key)) THEN
            existing := array_append(existing, product_key);
        ELSE
            accepted := accepted || jsonb_build_object(
                'id', product_key, 'title', product_title,
                'unit_price', unit_price::integer, 'stock', stock::integer);
        END IF;
    END LOOP;
    IF records = 0 THEN PERFORM shop.reject(400); END IF;

    chunks := (records + 49) / 50;
    INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, execution, context, state)
    VALUES (import_key, 'bloodline.catalog.product-import', import_key,
        jsonb_build_object('rows', accepted, 'total', records),
        jsonb_build_object('tenant', t, 'subject', who, 'mode', import_mode,
            'artifact_id', body->>'file_key', 'filename', filename), 'waiting');

    RETURN jsonb_build_object('transaction_id', import_key, 'summary', jsonb_build_object(
        'total', records, 'validated', jsonb_array_length(accepted),
        'rejected', records - jsonb_array_length(accepted), 'chunks', chunks, 'invalid', invalid,
        'existing', ARRAY(SELECT key FROM unnest(existing) AS keys(key) ORDER BY key COLLATE "C" LIMIT 20)));
END;
$$;

CREATE FUNCTION shop.catalog_import_confirm(t text, who text, rid text, body jsonb, import_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    job public.workflow_execution;
    product jsonb;
    products text[] := ARRAY[]::text[];
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    SELECT w.* INTO job
    FROM public.workflow_execution w
    WHERE w.workflow_id = 'bloodline.catalog.product-import'
      AND w.transaction_id = rid AND w.id = rid AND w.deleted_at IS NULL
      AND w.context->>'tenant' = t AND w.context->>'mode' = import_mode
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF job.state <> 'waiting' THEN PERFORM shop.reject(409); END IF;
    IF jsonb_array_length(job.execution->'rows') = 0 THEN PERFORM shop.reject(400); END IF;

    -- A conflict from publish aborts the whole request, including earlier rows.
    FOR product IN
        SELECT value FROM jsonb_array_elements(job.execution->'rows')
        ORDER BY value->>'id' COLLATE "C"
    LOOP
        PERFORM shop.publish(t, who, '', product);
        products := array_append(products, product->>'id');
    END LOOP;

    UPDATE public.workflow_execution
    SET state = 'done', updated_at = now(), execution = jsonb_build_object(
        'products', products, 'total', job.execution->'total')
    WHERE (workflow_id, transaction_id, run_id) = (job.workflow_id, job.transaction_id, job.run_id);

    RETURN jsonb_build_object('transaction_id', rid, 'mode', import_mode, 'status', 'confirmed',
        'inserted', cardinality(products), 'total', job.execution->'total', 'products', products);
END;
$$;

CREATE FUNCTION shop.api_productimport_stage(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_stage(t, who, body, 'chunks')
$$;

CREATE FUNCTION shop.api_productimport_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_confirm(t, who, rid, body, 'chunks')
$$;

CREATE FUNCTION shop.api_productimport_legacy_stage(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_stage(t, who, body, 'whole')
$$;

CREATE FUNCTION shop.api_productimport_legacy_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_confirm(t, who, rid, body, 'whole')
$$;

CREATE FUNCTION shop.catalog_export_csv(cells text[]) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT string_agg('"' || replace(regexp_replace(coalesce(cell.value, ''), '[[:cntrl:]]', '', 'g'),
        '"', '""') || '"', ',' ORDER BY cell.position)
    FROM unnest(cells) WITH ORDINALITY AS cell(value, position)
$$;

CREATE FUNCTION shop.catalog_export(t text, who text, body jsonb, resource text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    allowed_fields text[] := CASE resource WHEN 'products' THEN ARRAY['id', 'title', 'unit_price', 'stock', 'metadata']
        ELSE ARRAY['id', 'title', 'stock', 'available', 'reserved', 'on_hand', 'levels'] END;
    columns text[] := allowed_fields;
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}');
    query_fields text[];
    filters jsonb := coalesce(body->'filter', '{}');
    export_format text := coalesce(body->>'format', 'csv');
    page_size integer := 200;
    row_count integer;
    content text;
    export_key text := shop.uid('exp_');
    media text := CASE export_format WHEN 'csv' THEN 'text/csv' ELSE 'application/json' END;
    details jsonb;
    created_epoch bigint;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['fields', 'filter', 'batch_size', 'format'] <> '{}'
       OR export_format NOT IN ('csv', 'json')
       OR (body ? 'format' AND jsonb_typeof(body->'format') <> 'string')
       OR jsonb_typeof(filters) <> 'object'
       OR filters - ARRAY['id', 'title'] <> '{}'
       OR jsonb_typeof(query) <> 'object' OR query - 'fields' <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(filters) AS f(key, value)
        WHERE jsonb_typeof(f.value) <> 'string'
           OR octet_length(f.value #>> '{}') NOT BETWEEN 1 AND 64
           OR (f.value #>> '{}') ~ '[[:cntrl:]"]' OR strpos(f.value #>> '{}', chr(92)) > 0) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'batch_size' THEN
        IF jsonb_typeof(body->'batch_size') <> 'number' OR body->>'batch_size' !~ '^[0-9]{1,4}$' THEN
            PERFORM shop.reject(400);
        END IF;
        page_size := (body->>'batch_size')::integer;
        IF page_size NOT BETWEEN 1 AND 1000 THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF query ? 'fields' THEN
        IF jsonb_typeof(query->'fields') <> 'string' OR octet_length(query->>'fields') > 1024 THEN
            PERFORM shop.reject(400);
        END IF;
        query_fields := string_to_array(query->>'fields', ',');
        columns := query_fields;
    END IF;
    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'fields') > cardinality(allowed_fields) THEN PERFORM shop.reject(400); END IF;
        SELECT array_agg(entry.value #>> '{}' ORDER BY entry.position) INTO columns
        FROM jsonb_array_elements(body->'fields') WITH ORDINALITY AS entry(value, position);
        IF query_fields IS NOT NULL AND columns IS DISTINCT FROM query_fields THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF columns IS NULL OR cardinality(columns) NOT BETWEEN 1 AND cardinality(allowed_fields)
       OR NOT columns <@ allowed_fields
       OR cardinality(columns) <> (SELECT count(DISTINCT name) FROM unnest(columns) AS fields(name)) THEN
        PERFORM shop.reject(400);
    END IF;

    WITH inventory AS MATERIALIZED (
        SELECT owned.external_id AS id, owned.physical_id, i.title
        FROM shop.catalog_inventory_items(t, filters->>'id') owned
        JOIN public.inventory_item i ON i.id = owned.physical_id
        WHERE resource = 'inventory' AND (NOT filters ? 'title' OR i.title = filters->>'title')
        ORDER BY owned.external_id COLLATE "C" LIMIT page_size + 1
    ), products AS MATERIALIZED (
        SELECT p.* FROM shop.product_rows(t, false, filters->>'id') p
        WHERE resource = 'products' AND (NOT filters ? 'title' OR p.title = filters->>'title')
        ORDER BY p.id COLLATE "C" LIMIT page_size + 1
    ), documents AS (
        SELECT p.id, to_jsonb(p) - 'internal_id' AS document FROM products p
        UNION ALL
        SELECT i.id, jsonb_build_object('id', i.id, 'title', i.title, 'stock', totals.stock,
            'available', totals.on_hand - totals.reserved, 'reserved', totals.reserved,
            'on_hand', totals.on_hand, 'levels', totals.level_count)
        FROM inventory i
        CROSS JOIN LATERAL (
            SELECT coalesce(max(l.stocked_quantity) FILTER (WHERE l.id = 'ilevel_' || substr(i.physical_id, 7)),
                       sum(l.stocked_quantity), 0) AS stock,
                   coalesce(sum(l.reserved_quantity), 0) AS reserved,
                   coalesce(sum(l.stocked_quantity), 0) AS on_hand, count(*) AS level_count
            FROM public.inventory_level l
            JOIN public.stock_location s ON s.id = l.location_id AND s.deleted_at IS NULL
            WHERE l.inventory_item_id = i.physical_id AND l.deleted_at IS NULL
              AND (s.id = 'loc_' || t OR s.metadata->>'tenant' = t)
        ) totals
    )
    SELECT count(*), CASE export_format WHEN 'csv' THEN shop.catalog_export_csv(columns)
        || coalesce(E'\n' || string_agg(shop.catalog_export_csv(ARRAY(
            SELECT d.document->>f.name FROM unnest(columns)
                WITH ORDINALITY AS f(name, position) ORDER BY f.position)), E'\n' ORDER BY d.id COLLATE "C"), '')
        ELSE coalesce(jsonb_agg((
            SELECT jsonb_object_agg(f.name, d.document->f.name) FROM unnest(columns) AS f(name)
        ) ORDER BY d.id COLLATE "C"), '[]'::jsonb)::text END
    INTO row_count, content
    FROM documents d;

    IF row_count > page_size OR octet_length(content) > 65536 THEN PERFORM shop.reject(409); END IF;

    PERFORM shop.api_post_uploads(t, who, '', '', '', jsonb_build_object(
        'id', export_key, 'name', resource || '.' || export_format, 'media_type', media, 'content', content));
    details := jsonb_build_object('id', export_key, 'resource', resource, 'subject', who,
        'format', export_format, 'fields', columns, 'filter', filters, 'batch_size', page_size,
        'row_count', row_count, 'bytes', octet_length(content), 'artifact_id', export_key);
    INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, execution, context, state)
    VALUES (export_key, 'bloodline.catalog.data-export', export_key, details,
        jsonb_build_object('tenant', t, 'subject', who), 'done')
    RETURNING extract(epoch FROM created_at AT TIME ZONE 'UTC')::bigint INTO created_epoch;

    RETURN jsonb_build_object('transaction_id', export_key,
        'export', details || jsonb_build_object('created_at', created_epoch));
END;
$$;

CREATE FUNCTION shop.api_dataexports_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_export(t, who, body, 'products')
$$;

CREATE FUNCTION shop.api_dataexports_inventory(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_export(t, who, body, 'inventory')
$$;

GRANT SELECT, INSERT (id, workflow_id, transaction_id, execution, context, state),
    UPDATE (execution, state, updated_at) ON public.workflow_execution TO shop;
GRANT SELECT (id, deleted_at, metadata) ON public.stock_location TO shop;
