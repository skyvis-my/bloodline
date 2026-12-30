-- P15 Customer READ enhancements: address-expanded export projection.
-- These shop.p15_* functions supplement the existing admin customer SQL
-- by adding relational expansion support for customer exports.

-- Project a customer document with optional address expansion for export payloads.
-- Unlike shop.admin_customer_details which is tuned for inline API responses,
-- this function produces a flat export-friendly shape with embedded addresses.
CREATE FUNCTION shop.p15_customer_export_document(c public.customer, expand_addresses boolean)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', coalesce(c.metadata->>'subject', c.id),
        'email', c.email,
        'first_name', c.first_name,
        'last_name', c.last_name,
        'company_name', c.company_name,
        'phone', c.phone,
        'has_account', c.has_account,
        'created_at', extract(epoch FROM c.created_at)::bigint,
        'updated_at', extract(epoch FROM c.updated_at)::bigint
    ) || CASE WHEN expand_addresses THEN jsonb_build_object('addresses', (
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'id', a.id,
            'address_name', a.address_name,
            'is_default_shipping', a.is_default_shipping,
            'is_default_billing', a.is_default_billing,
            'company', a.company,
            'first_name', a.first_name,
            'last_name', a.last_name,
            'address_1', a.address_1,
            'address_2', a.address_2,
            'city', a.city,
            'country_code', a.country_code,
            'province', a.province,
            'postal_code', a.postal_code,
            'phone', a.phone,
            'metadata', coalesce(a.metadata->'profile', '{}'::jsonb)
        ) ORDER BY a.created_at, a.id), '[]'::jsonb)
        FROM public.customer_address a
        WHERE a.customer_id = c.id AND a.deleted_at IS NULL
    )) ELSE '{}'::jsonb END
$$;

-- Enhanced customer export with address expansion support.
-- Supports the same filters and formats as shop.api_dataexports_customers
-- but adds *addresses field expansion for JSON exports.
CREATE FUNCTION shop.p15_dataexports_customers_with_addresses(
    t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    default_fields text[] := ARRAY['id', 'subject', 'email', 'first_name', 'last_name', 'phone',
                                   'company_name', 'has_account', 'created_at', 'updated_at'];
    fields text[];
    query_fields text[];
    filters jsonb := coalesce(body->'filter', '{}'::jsonb);
    format text := coalesce(body->>'format', 'csv');
    batch_size integer;
    expand_addresses boolean;
    artifact_id text;
    exported_count bigint;
    data text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['fields', 'filter', 'format', 'batch_size'] <> '{}'::jsonb
       OR (body ? 'format' AND (jsonb_typeof(body->'format') = 'string'
                               AND format IN ('csv', 'json')) IS NOT TRUE)
       OR (body ? 'batch_size' AND (jsonb_typeof(body->'batch_size') = 'number'
                                   AND body->>'batch_size' ~ '^[0-9]{1,4}$') IS NOT TRUE)
       OR jsonb_typeof(filters) <> 'object'
       OR filters - ARRAY['id', 'subject', 'email'] <> '{}'::jsonb
       OR jsonb_typeof(query) <> 'object' OR query - 'fields' <> '{}'::jsonb
       OR (query ? 'fields' AND (jsonb_typeof(query->'fields') = 'string'
                                 AND octet_length(query->>'fields') BETWEEN 1 AND 1024) IS NOT TRUE)
    THEN PERFORM shop.reject(400); END IF;

    batch_size := coalesce((body->>'batch_size')::integer, 200);
    IF batch_size NOT BETWEEN 1 AND 1000 OR EXISTS (
        SELECT FROM jsonb_each(filters)
        WHERE jsonb_typeof(value) <> 'string'
           OR octet_length(value#>>'{}') NOT BETWEEN 1 AND 64
           OR value#>>'{}' ~ '[[:cntrl:]"]' OR strpos(value#>>'{}', chr(92)) > 0)
    THEN PERFORM shop.reject(400); END IF;

    IF query ? 'fields' THEN query_fields := string_to_array(query->>'fields', ','); END IF;
    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'fields') NOT BETWEEN 1 AND 16 OR EXISTS (
            SELECT FROM jsonb_array_elements(body->'fields') AS f(value)
            WHERE jsonb_typeof(value) <> 'string')
        THEN PERFORM shop.reject(400); END IF;
        fields := ARRAY(SELECT value FROM jsonb_array_elements_text(body->'fields') AS f(value));
        IF query_fields IS NOT NULL AND fields <> query_fields THEN PERFORM shop.reject(400); END IF;
    END IF;
    fields := coalesce(fields, query_fields, default_fields);

    -- Detect address expansion request
    expand_addresses := '*addresses' = ANY(fields) OR 'addresses.*' = ANY(fields);
    -- Remove address expansion markers from flat field list for CSV compatibility
    IF expand_addresses THEN
        fields := ARRAY(SELECT f FROM unnest(fields) f WHERE f NOT IN ('*addresses', 'addresses.*'));
        IF cardinality(fields) = 0 THEN fields := default_fields; END IF;
    END IF;

    IF NOT fields <@ default_fields
       OR (SELECT count(DISTINCT field) FROM unnest(fields) AS f(field)) <> cardinality(fields)
    THEN PERFORM shop.reject(400); END IF;

    WITH picked AS (
        SELECT c.id, c.created_at, coalesce(c.metadata->>'subject', c.id) AS subject,
               shop.p15_customer_export_document(c, expand_addresses AND format = 'json') AS document
        FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND (NOT filters ? 'id' OR coalesce(c.metadata->>'subject', c.id) = filters->>'id')
          AND (NOT filters ? 'subject' OR coalesce(c.metadata->>'subject', c.id) = filters->>'subject')
          AND (NOT filters ? 'email' OR c.email = filters->>'email')
        ORDER BY c.created_at, subject, c.id
        LIMIT batch_size + 1
    ), projected AS (
        SELECT p.id, p.created_at, p.subject,
            CASE WHEN format = 'csv' THEN
                shop.customer_export_csv(array_agg(p.document->>f.column_name ORDER BY f.position))
            ELSE
                json_object_agg(f.column_name, p.document->f.column_name ORDER BY f.position)::text
            END AS line
        FROM picked p CROSS JOIN unnest(fields) WITH ORDINALITY AS f(column_name, position)
        GROUP BY p.id, p.created_at, p.subject
    )
    SELECT count(*), string_agg(line, CASE WHEN format = 'csv' THEN chr(10) ELSE ',' END
                               ORDER BY created_at, subject, id)
    INTO exported_count, data FROM projected;

    IF format = 'csv' THEN
        data := shop.customer_export_csv(fields)
                || CASE WHEN exported_count = 0 THEN '' ELSE chr(10) || data END;
    ELSE
        data := '[' || coalesce(data, '') || ']';
    END IF;
    IF exported_count > batch_size OR octet_length(data) > 65536 THEN PERFORM shop.reject(409); END IF;

    artifact_id := shop.uid('exp_');
    PERFORM shop.api_post_uploads(t, who, '', '', '', jsonb_build_object(
        'id', artifact_id, 'name', 'customers.' || format, 'content', data,
        'media_type', CASE WHEN format = 'csv' THEN 'text/csv' ELSE 'application/json' END));
    RETURN jsonb_build_object('transaction_id', artifact_id, 'export', jsonb_build_object(
        'id', artifact_id, 'resource', 'customers', 'subject', who, 'format', format,
        'fields', fields, 'filter', filters, 'batch_size', batch_size, 'row_count', exported_count,
        'bytes', octet_length(data), 'artifact_id', artifact_id,
        'created_at', extract(epoch FROM CURRENT_TIMESTAMP)::bigint));
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.p15_customer_export_document(public.customer, boolean),
    shop.p15_dataexports_customers_with_addresses(text,text,text,text,text,jsonb)
FROM PUBLIC;
