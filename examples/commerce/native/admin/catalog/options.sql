-- The Medusa option title is globally unique for non-exclusive options. Namespace
-- the stored title and keep the tenant's public handle in the option metadata.
CREATE FUNCTION shop.catalog_option_defs(t text)
RETURNS TABLE (internal_id text, id text, document jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT o.id, coalesce(o.metadata->>'external_id', o.id),
        jsonb_build_object('id', coalesce(o.metadata->>'external_id', o.id), 'title',
            coalesce(o.metadata->>'external_id', o.title), 'is_exclusive', o.is_exclusive,
            'metadata', coalesce(o.metadata->'properties', '{}'::jsonb), 'created_at', o.created_at)
    FROM public.product_option o
    WHERE o.deleted_at IS NULL AND (o.metadata->>'tenant' = t OR
        (o.metadata->>'tenant' IS NULL AND EXISTS (
            SELECT FROM public.product_product_option l JOIN public.product p ON p.id = l.product_id
            WHERE l.product_option_id = o.id AND l.deleted_at IS NULL
              AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        )));
$$;

CREATE FUNCTION shop.catalog_option_values(t text, product_key text DEFAULT NULL)
RETURNS TABLE (id text, value text, rank integer)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT legacy.key, legacy.value, NULL::integer
    FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
    CROSS JOIN LATERAL jsonb_each_text(CASE WHEN jsonb_typeof(v.metadata->'options') = 'object'
        THEN v.metadata->'options' END) legacy
    WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
        AND (product_key IS NULL OR p.id = product_key)
    UNION ALL
    SELECT d.id, v.value, v.rank
    FROM shop.catalog_option_defs(t) d JOIN public.product_option o ON o.id = d.internal_id
    JOIN public.product_option_value v ON v.option_id = o.id AND v.deleted_at IS NULL
    WHERE (
        product_key IS NULL AND o.metadata->>'tenant' = t
    ) OR EXISTS (
        SELECT FROM public.product_product_option link
        JOIN public.product p ON p.id = link.product_id AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        JOIN public.product_product_option_value choice ON choice.product_product_option_id = link.id
            AND choice.product_option_value_id = v.id AND choice.deleted_at IS NULL
        WHERE link.product_option_id = o.id AND link.deleted_at IS NULL
            AND (product_key IS NULL OR p.id = product_key)
            -- The old product-scoped listing used variant values. Preserve that
            -- behavior for example-owned definitions and include native seeded choices.
            AND (product_key IS NULL OR o.metadata->>'tenant' IS NULL)
    );
$$;

CREATE FUNCTION shop.catalog_option_read(t text, k text, full_document boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE result jsonb;
BEGIN
    SELECT jsonb_build_object('id', k, 'values', coalesce((
        SELECT jsonb_agg(DISTINCT v.value ORDER BY v.value)
        FROM shop.catalog_option_values(t) v WHERE v.id = k
    ), '[]'::jsonb)) INTO result
    WHERE EXISTS (SELECT FROM shop.catalog_option_defs(t) o WHERE o.id = k)
       OR EXISTS (SELECT FROM shop.catalog_option_values(t) v WHERE v.id = k);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF full_document THEN
        result := result || (SELECT o.document FROM shop.catalog_option_defs(t) o WHERE o.id = k) ||
            jsonb_build_object('ranks', coalesce((
                SELECT jsonb_object_agg(v.value, v.rank)
                FROM shop.catalog_option_values(t) v WHERE v.id = k AND v.rank IS NOT NULL
            ), '{}'::jsonb));
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_product_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH values_by_id AS (
        SELECT v.id, jsonb_agg(DISTINCT v.value ORDER BY v.value) AS values
        FROM shop.catalog_option_values(t) v GROUP BY v.id
    ), options AS (
        SELECT coalesce(o.id, v.id) AS id, coalesce(v.values, '[]'::jsonb) AS values
        FROM shop.catalog_option_defs(t) o FULL JOIN values_by_id v ON v.id = o.id
    )
    SELECT jsonb_build_object('product_options', coalesce(jsonb_agg(to_jsonb(options) ORDER BY id), '[]'::jsonb),
        'count', count(*)) FROM options;
$$;

CREATE FUNCTION shop.api_get_product_options_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('product_option', shop.catalog_option_read(t, rid, false));
$$;

CREATE FUNCTION shop.api_get_product_options_id_values(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('product_option_id', rid, 'product_option_values',
        coalesce(jsonb_agg(jsonb_build_object('product_option_id', rid, 'value', v.value)
            ORDER BY v.value), '[]'::jsonb), 'count', count(*))
    FROM jsonb_array_elements(shop.catalog_option_read(t, rid, false)->'values') v(value);
$$;

CREATE FUNCTION shop.api_get_product_options_id_values_value(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT (shop.catalog_option_read(t, rid, false)->'values' ? sub_id) THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN jsonb_build_object('product_option_value', jsonb_build_object('product_option_id', rid, 'value', sub_id));
END;
$$;

CREATE FUNCTION shop.api_get_products_id_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE product_key text := shop.pid(t, rid);
BEGIN
    IF NOT EXISTS (SELECT FROM public.product p WHERE p.id = product_key AND p.metadata->>'external_id' = rid
        AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL) THEN PERFORM shop.reject(404); END IF;
    RETURN (SELECT jsonb_build_object('product_id', rid,
        'product_options', coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.id), '[]'::jsonb), 'count', count(*))
        FROM (SELECT v.id, jsonb_agg(DISTINCT v.value ORDER BY v.value) AS values
            FROM shop.catalog_option_values(t, product_key) v GROUP BY v.id) o);
END;
$$;

CREATE FUNCTION shop.catalog_option_choice(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT octet_length(value) BETWEEN 1 AND 64 AND btrim(value) <> ''
        AND value COLLATE "C" !~ '[^ -~]' AND value !~ '[/#?%]';
$$;

CREATE FUNCTION shop.catalog_option_validate_ranks(ranks jsonb, offered jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF ranks IS NULL THEN RETURN; END IF;
    IF jsonb_typeof(ranks) <> 'object' OR octet_length(ranks::text) > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(ranks) r WHERE jsonb_typeof(r.value) <> 'number'
        OR (r.value #>> '{}') !~ '^-?[0-9]{1,10}$' OR NOT (coalesce(offered, '[]'::jsonb) ? r.key)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each_text(ranks) r
        WHERE r.value::bigint NOT BETWEEN -2147483648 AND 2147483647) THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.catalog_option_create(t text, body jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE k text := body->>'title';
DECLARE oid text := shop.uid('opt_');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['title','values','is_exclusive','metadata','ranks'] <> '{}'::jsonb
        OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string' OR k !~ '^[a-z0-9_-]{1,64}$'
        OR jsonb_typeof(body->'values') IS DISTINCT FROM 'array'
        OR jsonb_typeof(body->'is_exclusive') <> 'boolean'
        OR jsonb_typeof(body->'metadata') NOT IN ('object', 'null')
        OR octet_length((body->'metadata')::text) > 1024 THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(body->'values') NOT BETWEEN 1 AND 32 OR EXISTS (
        SELECT FROM jsonb_array_elements(body->'values') v(value)
        WHERE jsonb_typeof(v.value) <> 'string' OR NOT shop.catalog_option_choice(v.value #>> '{}')
    ) OR (SELECT count(DISTINCT v.value) FROM jsonb_array_elements(body->'values') v(value))
        <> jsonb_array_length(body->'values') THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.catalog_option_validate_ranks(body->'ranks', body->'values');

    PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
    IF EXISTS (SELECT FROM shop.catalog_option_defs(t) o WHERE o.id = k) THEN
        PERFORM shop.reject(409);
    END IF;
    INSERT INTO public.product_option (id, title, is_exclusive, metadata)
    VALUES (oid, t || ':' || k, coalesce((body->>'is_exclusive')::boolean, false),
        jsonb_build_object('tenant', t, 'external_id', k, 'properties',
            coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb)));
    INSERT INTO public.product_option_value (id, option_id, value, rank)
    SELECT shop.uid('optval_'), oid, v.value, (body->'ranks'->>v.value)::integer
    FROM jsonb_array_elements_text(body->'values') v(value);
    RETURN k;
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409); RETURN NULL;
END;
$$;

CREATE FUNCTION shop.api_optionbatch_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE k text;
BEGIN
    k := shop.catalog_option_create(t, body);
    RETURN jsonb_build_object('product_option', shop.catalog_option_read(t, k, true));
END;
$$;

CREATE FUNCTION shop.api_optionbatch_products_id_options_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE product_key text := shop.pid(t, rid);
DECLARE entry jsonb;
DECLARE k text;
DECLARE oid text;
DECLARE lid text;
DECLARE fresh boolean;
DECLARE adding text[] := ARRAY[]::text[];
DECLARE removing text[] := ARRAY[]::text[];
DECLARE result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['add', 'remove'] <> '{}'::jsonb
        OR jsonb_typeof(body->'add') IS DISTINCT FROM 'array'
        OR jsonb_typeof(body->'remove') IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(body->'add') > 16 OR jsonb_array_length(body->'remove') > 16
        OR (body->'add' = '[]'::jsonb AND body->'remove' = '[]'::jsonb) THEN PERFORM shop.reject(400); END IF;

    FOR entry IN SELECT value FROM jsonb_array_elements(body->'add') LOOP
        IF jsonb_typeof(entry) = 'object' AND jsonb_typeof(entry->'title') = 'string' THEN
            k := entry->>'title';
        ELSIF jsonb_typeof(entry) = 'string' THEN
            k := entry #>> '{}';
        ELSIF jsonb_typeof(entry) = 'object' AND entry - 'id' = '{}'::jsonb
            AND jsonb_typeof(entry->'id') = 'string' THEN
            k := entry->>'id';
        ELSE
            PERFORM shop.reject(400);
        END IF;
        IF k !~ '^[a-z0-9_-]{1,64}$' OR k = ANY(adding) THEN PERFORM shop.reject(400); END IF;
        adding := array_append(adding, k);
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(body->'remove') LOOP
        k := entry #>> '{}';
        IF jsonb_typeof(entry) <> 'string' OR k !~ '^[a-z0-9_-]{1,64}$'
            OR k = ANY(adding) OR k = ANY(removing) THEN PERFORM shop.reject(400); END IF;
        removing := array_append(removing, k);
    END LOOP;

    PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
    PERFORM FROM public.product p WHERE p.id = product_key AND p.metadata->>'external_id' = rid
        AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    FOR entry IN SELECT value FROM jsonb_array_elements(body->'add') LOOP
        fresh := jsonb_typeof(entry) = 'object' AND entry ? 'title';
        IF fresh THEN
            k := shop.catalog_option_create(t, entry);
        ELSE
            k := coalesce(entry->>'id', entry #>> '{}');
        END IF;
        SELECT o.id INTO oid FROM public.product_option o
        WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = t AND o.metadata->>'external_id' = k
        FOR NO KEY UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF EXISTS (SELECT FROM public.product_product_option l WHERE l.product_id = product_key
            AND l.product_option_id = oid AND l.deleted_at IS NULL) THEN CONTINUE; END IF;
        lid := shop.uid('po_');
        INSERT INTO public.product_product_option (id, product_id, product_option_id)
        VALUES (lid, product_key, oid);
        INSERT INTO public.product_product_option_value (id, product_product_option_id, product_option_value_id)
        SELECT shop.uid('pov_'), lid, v.id FROM public.product_option_value v
        WHERE v.option_id = oid AND v.deleted_at IS NULL;
    END LOOP;

    FOREACH k IN ARRAY removing LOOP
        SELECT d.internal_id INTO oid FROM shop.catalog_option_defs(t) d WHERE d.id = k;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        WITH removed AS (
            UPDATE public.product_product_option l SET deleted_at = now(), updated_at = now()
            WHERE l.product_id = product_key AND l.product_option_id = oid AND l.deleted_at IS NULL
            RETURNING l.id
        )
        UPDATE public.product_product_option_value c SET deleted_at = now(), updated_at = now()
        FROM removed WHERE c.product_product_option_id = removed.id AND c.deleted_at IS NULL;
    END LOOP;

    SELECT jsonb_build_object('product', (to_jsonb(p) - ARRAY['metadata', 'internal_id']) ||
        jsonb_build_object('options', coalesce((
            SELECT jsonb_agg(shop.catalog_option_read(t, d.id, false) ||
                jsonb_build_object('is_exclusive', d.document->'is_exclusive') ORDER BY d.id)
            FROM public.product_product_option l
            JOIN shop.catalog_option_defs(t) d ON d.internal_id = l.product_option_id
            WHERE l.product_id = product_key AND l.deleted_at IS NULL
        ), '[]'::jsonb)))
    INTO result FROM shop.product_rows(t, false, rid) p;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.catalog_option_revise(t text, k text, old_value text, removing boolean, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE oid text;
DECLARE vid text;
DECLARE next_value text;
BEGIN
    IF k !~ '^[a-z0-9_-]{1,64}$'
        OR (old_value <> '' AND NOT shop.catalog_option_choice(old_value))
        OR (NOT removing AND (jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
            OR jsonb_typeof(body->'metadata') NOT IN ('object', 'null')
            OR octet_length((body->'metadata')::text) > 1024)) THEN PERFORM shop.reject(400); END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
    SELECT o.id INTO oid FROM public.product_option o
    WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = t AND o.metadata->>'external_id' = k
    FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF old_value = '' THEN
        IF removing THEN
            IF EXISTS (SELECT FROM public.product_product_option l WHERE l.product_option_id = oid
                AND l.deleted_at IS NULL) OR EXISTS (
                SELECT FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
                WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
                  AND v.metadata->'options' ? k
            ) OR EXISTS (
                SELECT FROM public.product_option_value v JOIN public.product_variant_option l ON l.option_value_id = v.id
                JOIN public.product_variant variant ON variant.id = l.variant_id
                WHERE v.option_id = oid AND v.deleted_at IS NULL AND variant.deleted_at IS NULL
            ) THEN PERFORM shop.reject(409); END IF;
            UPDATE public.product_option SET deleted_at = now(), updated_at = now() WHERE id = oid;
            UPDATE public.product_option_value SET deleted_at = now(), updated_at = now()
            WHERE option_id = oid AND deleted_at IS NULL;
        ELSE
            IF body - ARRAY['is_exclusive','metadata','ranks'] <> '{}'::jsonb
                OR jsonb_typeof(body->'is_exclusive') <> 'boolean' THEN PERFORM shop.reject(400); END IF;
            PERFORM shop.catalog_option_validate_ranks(body->'ranks', (SELECT jsonb_agg(v.value)
                FROM public.product_option_value v WHERE v.option_id = oid AND v.deleted_at IS NULL));
            UPDATE public.product_option o SET is_exclusive = coalesce((body->>'is_exclusive')::boolean, o.is_exclusive),
                metadata = CASE WHEN body ? 'metadata' THEN o.metadata || jsonb_build_object('properties',
                    coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb)) ELSE o.metadata END,
                updated_at = now() WHERE o.id = oid;
            IF body ? 'ranks' THEN
                UPDATE public.product_option_value v SET rank = (body->'ranks'->>v.value)::integer,
                    updated_at = now() WHERE v.option_id = oid AND v.deleted_at IS NULL;
            END IF;
        END IF;
    ELSE
        SELECT v.id INTO vid FROM public.product_option_value v
        WHERE v.option_id = oid AND v.value = old_value AND v.deleted_at IS NULL FOR NO KEY UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        next_value := coalesce(body->>'value', old_value);
        IF NOT removing AND (body - ARRAY['value','metadata'] <> '{}'::jsonb
            OR jsonb_typeof(body->'value') <> 'string' OR NOT shop.catalog_option_choice(next_value)) THEN
            PERFORM shop.reject(400);
        END IF;
        IF (removing OR next_value <> old_value) AND (
            EXISTS (SELECT FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
                WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
                    AND v.metadata->'options'->>k = old_value)
            OR EXISTS (SELECT FROM public.product_variant_option l JOIN public.product_variant v ON v.id = l.variant_id
                WHERE l.option_value_id = vid AND v.deleted_at IS NULL)
        ) THEN PERFORM shop.reject(409); END IF;
        IF removing THEN
            UPDATE public.product_product_option_value SET deleted_at = now(), updated_at = now()
            WHERE product_option_value_id = vid AND deleted_at IS NULL;
            UPDATE public.product_option_value SET deleted_at = now(), updated_at = now() WHERE id = vid;
        ELSE
            UPDATE public.product_option_value v SET value = next_value,
                metadata = CASE WHEN body ? 'metadata' THEN coalesce(nullif(body->'metadata', 'null'::jsonb),
                    '{}'::jsonb) ELSE v.metadata END, updated_at = now() WHERE v.id = vid;
        END IF;
    END IF;
    IF removing THEN
        RETURN jsonb_build_object('deleted', true, 'id', coalesce(nullif(old_value, ''), k));
    END IF;
    RETURN jsonb_build_object('product_option', shop.catalog_option_read(t, k, true));
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409); RETURN NULL;
END;
$$;

CREATE FUNCTION shop.api_option_change(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_option_revise(t, rid, '', false, body);
$$;

CREATE FUNCTION shop.api_option_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_option_revise(t, rid, '', true, '{}'::jsonb);
$$;

CREATE FUNCTION shop.api_option_value_change(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_option_revise(t, rid, sub_id, false, body);
$$;

CREATE FUNCTION shop.api_option_value_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_option_revise(t, rid, sub_id, true, '{}'::jsonb);
$$;

GRANT UPDATE (updated_at) ON public.product TO shop;
GRANT SELECT ON public.product_variant_option TO shop;
GRANT INSERT ON public.product_option, public.product_option_value, public.product_product_option,
    public.product_product_option_value TO shop;
GRANT UPDATE (is_exclusive, metadata, updated_at, deleted_at) ON public.product_option TO shop;
GRANT UPDATE (value, rank, metadata, updated_at, deleted_at) ON public.product_option_value TO shop;
GRANT UPDATE (updated_at, deleted_at) ON public.product_product_option,
    public.product_product_option_value TO shop;
