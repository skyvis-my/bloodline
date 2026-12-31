CREATE FUNCTION shop.admin_customer_find(t text, rid text) RETURNS public.customer
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
BEGIN
    SELECT c.* INTO customer
    FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
      AND (c.id = rid OR c.metadata->>'subject' = rid)
    ORDER BY (c.id = rid) DESC, c.created_at, c.id
    LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN customer;
END $$;

CREATE FUNCTION shop.admin_customer_lock(t text, rid text) RETURNS public.customer
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer := shop.admin_customer_find(t, rid);
BEGIN
    SELECT c.* INTO customer FROM public.customer c
    WHERE c.id = customer.id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN customer;
END $$;

CREATE FUNCTION shop.admin_customer_document(c public.customer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', coalesce(c.metadata->>'subject', c.id), 'subject', coalesce(c.metadata->>'subject', c.id),
        'email', c.email, 'company_name', c.company_name, 'first_name', c.first_name,
        'last_name', c.last_name, 'phone', c.phone, 'has_account', c.has_account,
        'metadata', coalesce(c.metadata->'profile', '{}'::jsonb),
        'created_at', extract(epoch FROM c.created_at)::bigint,
        'updated_at', extract(epoch FROM c.updated_at)::bigint)
$$;

CREATE FUNCTION shop.admin_customer_details(c public.customer, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.admin_customer_document(c)
    || CASE WHEN '*groups' = ANY(fields) THEN jsonb_build_object('groups', (
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', coalesce(g.metadata->>'label', g.name))
                                  ORDER BY g.id), '[]'::jsonb)
        FROM public.customer_group_customer m JOIN public.customer_group g ON g.id = m.customer_group_id
        WHERE m.customer_id = c.id AND m.deleted_at IS NULL AND g.deleted_at IS NULL
          AND g.metadata->>'tenant' = c.metadata->>'tenant'
    )) ELSE '{}'::jsonb END
    || CASE WHEN '*addresses' = ANY(fields) THEN jsonb_build_object('addresses', (
        SELECT coalesce(jsonb_agg(shop.address_document(a)
                           || jsonb_build_object('customer_id', coalesce(c.metadata->>'subject', c.id))
                           ORDER BY a.created_at, a.id), '[]'::jsonb)
        FROM public.customer_address a
        WHERE a.customer_id = c.id AND a.deleted_at IS NULL
    )) ELSE '{}'::jsonb END
$$;

CREATE FUNCTION shop.admin_customer_query(body jsonb, single boolean) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := string_to_array(body->>'fields', ',');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 8192
       OR body - ARRAY['q', 'email', 'groups', 'groups[]', 'customer_group_id', 'fields', 'limit', 'offset']
         <> '{}'::jsonb
       OR (single AND body - 'fields' <> '{}'::jsonb)
    THEN PERFORM shop.reject(400); END IF;

    IF EXISTS (SELECT FROM jsonb_each(body)
        WHERE (jsonb_typeof(value) <> 'string' OR value = '""'::jsonb)
          AND NOT (key IN ('groups', 'groups[]') AND jsonb_typeof(value) = 'array'))
       OR (SELECT count(*) FROM jsonb_object_keys(body - ARRAY['q', 'email', 'fields', 'limit', 'offset'])) > 1
       OR (fields IS NOT NULL AND (
           NOT fields <@ ARRAY['*groups', '*addresses']
           OR (SELECT count(DISTINCT field) FROM unnest(fields) AS f(field)) <> cardinality(fields)))
    THEN PERFORM shop.reject(400); END IF;

    IF EXISTS (
        SELECT FROM jsonb_each(body) f
        CROSS JOIN LATERAL jsonb_array_elements(
            CASE WHEN jsonb_typeof(f.value) = 'array' THEN f.value ELSE '[]'::jsonb END) AS item(value)
        WHERE jsonb_typeof(item.value) <> 'string' OR item.value = '""'::jsonb
    ) OR body->'groups' = '[]'::jsonb OR body->'groups[]' = '[]'::jsonb
    THEN PERFORM shop.reject(400); END IF;
    RETURN fields;
END $$;

-- Medusa paginates the customer list with limit 50 and offset 0 defaults and
-- reports the whole filtered total next to the requested page.
CREATE FUNCTION shop.api_get_customers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := shop.admin_customer_query(body, false);
    group_filter jsonb := coalesce(body->'groups', body->'groups[]', body->'customer_group_id');
    take integer := shop.ops_page(body->>'limit', 50, 100);
    skip integer := shop.ops_page(body->>'offset', 0, 1000000);
    result jsonb;
BEGIN
    WITH matched AS (
        SELECT c.* FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND (NOT body ? 'email' OR lower(c.email) = lower(body->>'email'))
          AND (NOT body ? 'q' OR strpos(lower(concat_ws(' ', c.email, c.first_name, c.last_name,
                                    c.company_name, c.phone)), lower(body->>'q')) > 0)
          AND (group_filter IS NULL OR EXISTS (
               SELECT FROM public.customer_group_customer m
               JOIN public.customer_group g ON g.id = m.customer_group_id
               WHERE m.customer_id = c.id AND m.deleted_at IS NULL AND group_filter ? g.id
                 AND g.deleted_at IS NULL AND g.metadata->>'tenant' = t))
    ), picked AS (
        SELECT m.* FROM matched m
        ORDER BY m.created_at, coalesce(m.metadata->>'subject', m.id), m.id
        LIMIT take OFFSET skip
    )
    SELECT jsonb_build_object(
        'count', (SELECT count(*) FROM matched), 'limit', take, 'offset', skip,
        'customers', coalesce(jsonb_agg(shop.admin_customer_details(p, fields)
            ORDER BY p.created_at, coalesce(p.metadata->>'subject', p.id), p.id), '[]'::jsonb))
    INTO result FROM picked p;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_get_customers_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := shop.admin_customer_query(body, true);
    customer public.customer := shop.admin_customer_find(t, rid);
BEGIN
    RETURN jsonb_build_object('customer', shop.admin_customer_details(customer, fields));
END $$;

CREATE FUNCTION shop.api_post_customers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
    customer_id text := shop.uid('cus_');
    subject text := coalesce(body->>'subject', customer_id);
    profile jsonb;
    removed text[];
BEGIN
    IF body ? 'subject' AND (jsonb_typeof(body->'subject') <> 'string'
         OR subject COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
         OR NOT body ?& ARRAY['email', 'first_name', 'last_name', 'phone']
         OR body - ARRAY['subject', 'email', 'first_name', 'last_name', 'phone'] <> '{}'::jsonb)
    THEN PERFORM shop.reject(400); END IF;
    profile := shop.customer_profile_patch(body - 'subject', true);
    removed := ARRAY(SELECT key FROM jsonb_each(profile) WHERE value = '""'::jsonb);

    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.customer', t, subject)::text, 0));
    IF EXISTS (SELECT FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND (c.metadata->>'subject' = subject OR c.id = subject))
    THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.customer (id, email, company_name, first_name, last_name, phone, has_account, metadata)
    VALUES (customer_id, body->>'email', nullif(body->>'company_name',''), nullif(body->>'first_name',''),
            nullif(body->>'last_name',''), nullif(body->>'phone',''), body ? 'subject',
            jsonb_build_object('tenant', t, 'subject', subject, 'profile', profile - removed))
    RETURNING * INTO customer;
    RETURN jsonb_build_object('customer', shop.admin_customer_document(customer));
EXCEPTION WHEN unique_violation THEN
    IF body ? 'subject' THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.reject(400);
END $$;

CREATE FUNCTION shop.api_post_customers_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    profile jsonb := shop.customer_profile_patch(body, body ? 'email');
    removed text[] := ARRAY(SELECT key FROM jsonb_each(profile) WHERE value = '""'::jsonb);
    customer public.customer := shop.admin_customer_lock(t, rid);
BEGIN
    UPDATE public.customer c SET
        email = coalesce(body->>'email', c.email),
        company_name = nullif(coalesce(body->>'company_name', c.company_name), ''),
        first_name = nullif(coalesce(body->>'first_name', c.first_name), ''),
        last_name = nullif(coalesce(body->>'last_name', c.last_name), ''),
        phone = nullif(coalesce(body->>'phone', c.phone), ''),
        metadata = c.metadata || jsonb_build_object('profile',
            (coalesce(c.metadata->'profile', '{}'::jsonb) || profile) - removed),
        updated_at = CURRENT_TIMESTAMP
    WHERE c.id = customer.id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    RETURNING * INTO customer;
    RETURN jsonb_build_object('customer', shop.admin_customer_document(customer));
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(400);
END $$;

CREATE FUNCTION shop.api_customerremove_delete_customers_id(
    t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
    detached bigint;
    addresses bigint;
    groups jsonb;
BEGIN
    IF coalesce(body, '{}'::jsonb) <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    customer := shop.admin_customer_lock(t, rid);
    IF customer.metadata ? 'credit' THEN PERFORM shop.reject(409); END IF;

    -- Linking a cart takes its row lock before the customer lock. Refuse a
    -- contended removal and roll back so the linking transaction can finish.
    PERFORM FROM public.cart c WHERE c.customer_id = customer.id AND c.metadata->>'tenant' = t
      FOR UPDATE NOWAIT;
    UPDATE public.cart c SET customer_id = NULL, updated_at = CURRENT_TIMESTAMP
    WHERE c.customer_id = customer.id AND c.metadata->>'tenant' = t;
    GET DIAGNOSTICS detached = ROW_COUNT;

    WITH removed AS (
        UPDATE public.customer_group_customer SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE customer_id = customer.id AND deleted_at IS NULL
        RETURNING customer_group_id
    )
    SELECT coalesce(jsonb_agg(customer_group_id ORDER BY customer_group_id), '[]'::jsonb)
    INTO groups FROM removed;

    UPDATE public.customer_address SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP,
        is_default_billing = false, is_default_shipping = false
    WHERE customer_id = customer.id AND deleted_at IS NULL;
    GET DIAGNOSTICS addresses = ROW_COUNT;

    UPDATE public.customer c SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP,
        metadata = c.metadata || jsonb_build_object('removal', jsonb_build_object(
            'actor', who, 'memberships', groups, 'detached', detached, 'addresses', addresses))
    WHERE c.id = customer.id AND c.metadata->>'tenant' = t;
    RETURN jsonb_build_object('id', coalesce(customer.metadata->>'subject', customer.id),
                              'object', 'customer', 'deleted', true);
EXCEPTION WHEN lock_not_available THEN
    PERFORM shop.reject(409);
END $$;

GRANT UPDATE (email, deleted_at) ON public.customer TO shop;
GRANT SELECT ON public.customer_group, public.customer_group_customer TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.customer_group_customer TO shop;

CREATE FUNCTION shop.customer_export_csv(cells text[]) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT string_agg('"' || replace(regexp_replace(coalesce(cell, ''), '[[:cntrl:]]', '', 'g'), '"', '""') || '"',
                      ',' ORDER BY position)
    FROM unnest(cells) WITH ORDINALITY AS f(cell, position)
$$;

CREATE FUNCTION shop.api_dataexports_customers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    default_fields text[] := ARRAY['id', 'subject', 'email', 'company_name', 'first_name', 'last_name',
                                   'phone', 'created_at', 'updated_at'];
    fields text[];
    query_fields text[];
    filters jsonb := coalesce(body->'filter', '{}'::jsonb) || CASE WHEN jsonb_typeof(query) = 'object'
        THEN query - 'fields' ELSE '{}'::jsonb END;
    format text := coalesce(body->>'format', 'csv');
    batch_size integer;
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
       OR jsonb_typeof(query) <> 'object'
       OR (body ? 'filter' AND jsonb_typeof(body->'filter') <> 'object')
       OR EXISTS (SELECT FROM jsonb_each(body->'filter') f
           WHERE query ? f.key AND query->f.key IS DISTINCT FROM f.value)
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
    IF NOT fields <@ default_fields
       OR (SELECT count(DISTINCT field) FROM unnest(fields) AS f(field)) <> cardinality(fields)
    THEN PERFORM shop.reject(400); END IF;

    WITH picked AS (
        SELECT c.id, c.created_at, coalesce(c.metadata->>'subject', c.id) AS subject,
               shop.admin_customer_document(c) AS document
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
