-- The Medusa option title is globally unique for non-exclusive options. Namespace
-- the stored title and keep the tenant's public handle in the option metadata.
CREATE FUNCTION shop.catalog_option_defs(t text)
RETURNS TABLE (internal_id text, id text, document jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT o.id, coalesce(o.metadata->>'external_id', o.id),
        jsonb_build_object('id', coalesce(o.metadata->>'external_id', o.id), 'title',
            coalesce(o.metadata->>'display_title', o.metadata->>'external_id', o.title), 'is_exclusive', o.is_exclusive,
            'metadata', coalesce(o.metadata->'properties', '{}'::jsonb), 'created_at', o.created_at,
            'updated_at', o.updated_at)
    FROM public.product_option o
    WHERE o.deleted_at IS NULL AND (o.metadata->>'tenant' = t OR
        (o.metadata->>'tenant' IS NULL AND EXISTS (
            SELECT FROM public.product_product_option l JOIN public.product p ON p.id = l.product_id
            WHERE l.product_option_id = o.id AND l.deleted_at IS NULL
              AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        )));
$$;

CREATE FUNCTION shop.catalog_option_values(t text, product_key text DEFAULT NULL)
RETURNS TABLE (id text, value text, rank integer, value_id text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT legacy.key, legacy.value, NULL::integer, NULL::text
    FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
    CROSS JOIN LATERAL jsonb_each_text(CASE WHEN jsonb_typeof(v.metadata->'options') = 'object'
        THEN v.metadata->'options' END) legacy
    WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
        AND (product_key IS NULL OR p.id = product_key)
    UNION ALL
    SELECT d.id, v.value, v.rank, v.id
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

-- Value objects keyed by option handle. A handle can be offered by both the legacy variant
-- metadata and native value rows, so rows collapse per value and keep a minted identifier
-- whenever one exists. Legacy-only values have no row, so their identifier stays null.
CREATE FUNCTION shop.catalog_option_value_docs(t text, product_key text DEFAULT NULL, term text DEFAULT NULL)
RETURNS TABLE (id text, entries jsonb, matched boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH choices AS (
        SELECT v.id, v.value, min(v.value_id) AS value_id, min(v.rank) AS rank
        FROM shop.catalog_option_values(t, product_key) v GROUP BY v.id, v.value
    )
    SELECT g.id, jsonb_agg(jsonb_build_object('id', g.value_id, 'value', g.value, 'rank', g.rank,
        'option_id', g.id) ORDER BY g.value),
        coalesce(bool_or(strpos(lower(g.value), lower(term)) > 0), false)
    FROM choices g GROUP BY g.id;
$$;

CREATE FUNCTION shop.catalog_option_read(t text, k text, full_document boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE result jsonb;
BEGIN
    SELECT jsonb_build_object('id', k, 'values', coalesce((
        SELECT d.entries FROM shop.catalog_option_value_docs(t) d WHERE d.id = k
    ), '[]'::jsonb)) INTO result
    WHERE EXISTS (SELECT FROM shop.catalog_option_defs(t) o WHERE o.id = k)
       OR EXISTS (SELECT FROM shop.catalog_option_values(t) v WHERE v.id = k);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF full_document THEN
        -- A variant-metadata-only handle has no definition row to merge, so its unknown
        -- fields are stated instead of dropped.
        result := result || coalesce((SELECT o.document FROM shop.catalog_option_defs(t) o WHERE o.id = k),
            jsonb_build_object('title', NULL, 'is_exclusive', false, 'metadata', '{}'::jsonb,
                'created_at', NULL, 'updated_at', NULL)) ||
            jsonb_build_object('ranks', coalesce((
                SELECT jsonb_object_agg(v.value, v.rank)
                FROM shop.catalog_option_values(t) v WHERE v.id = k AND v.rank IS NOT NULL
            ), '{}'::jsonb));
    END IF;
    RETURN result;
END;
$$;

-- GET filters stay bound data: only the names this file reads are accepted, and every value is
-- a short plain string, exactly like the product list page in sql/10_catalog.sql.
CREATE FUNCTION shop.catalog_option_query(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE term text := body->>'q';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['q','title','is_exclusive','limit','offset'] <> '{}'::jsonb
        OR (body ? 'title' AND (jsonb_typeof(body->'title') <> 'string' OR NOT shop.catalog_option_choice(body->>'title')))
        OR (body ? 'q' AND (octet_length(coalesce(term,'')) NOT BETWEEN 1 AND 64 OR term <> btrim(term)
            OR term ~ '[[:cntrl:]]'))
        OR (body ? 'is_exclusive' AND coalesce(lower(body->>'is_exclusive'),'') NOT IN ('true','false'))
        OR (body ? 'limit' AND coalesce(body->>'limit','') !~ '^[0-9]{1,7}$')
        OR (body ? 'offset' AND coalesce(body->>'offset','') !~ '^[0-9]{1,7}$') THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.api_get_product_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE term text := body->>'q';
DECLARE want_exclusive boolean := CASE WHEN body ? 'is_exclusive' THEN lower(body->>'is_exclusive')::boolean END;
DECLARE requested_limit text := body->>'limit';
DECLARE requested_offset text := body->>'offset';
DECLARE paged boolean;
DECLARE page_limit integer;
DECLARE page_offset integer;
DECLARE result jsonb;
BEGIN
    PERFORM shop.catalog_option_query(body);
    page_limit := coalesce(requested_limit::integer, CASE WHEN term IS NULL THEN 50 ELSE 20 END);
    page_offset := coalesce(requested_offset::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 50 OR page_offset NOT BETWEEN 0 AND 10000 THEN
        PERFORM shop.reject(400);
    END IF;
    -- An unfiltered admin listing keeps returning the whole tenant, as before; any filter or
    -- explicit page is bounded and echoes the window.
    paged := term IS NOT NULL OR body ? 'title' OR want_exclusive IS NOT NULL OR requested_limit IS NOT NULL
        OR requested_offset IS NOT NULL;

    WITH values_by_id AS (
        SELECT d.id, d.entries, d.matched FROM shop.catalog_option_value_docs(t, NULL, term) d
    ), matches AS (
        SELECT coalesce(o.id, v.id) AS id, coalesce(o.document, jsonb_build_object('id', coalesce(o.id, v.id),
            'title', NULL, 'is_exclusive', false, 'metadata', '{}'::jsonb, 'created_at', NULL,
            'updated_at', NULL)) || jsonb_build_object('values', coalesce(v.entries, '[]'::jsonb)) AS document
        FROM shop.catalog_option_defs(t) o FULL JOIN values_by_id v ON v.id = o.id
        WHERE (term IS NULL OR strpos(lower(coalesce(o.document->>'title', coalesce(o.id, v.id))),
                lower(term)) > 0 OR coalesce(v.matched, false))
          AND (want_exclusive IS NULL OR coalesce((o.document->>'is_exclusive')::boolean, false) = want_exclusive)
          AND (NOT body ? 'title' OR o.document->>'title'=body->>'title')
    ), page AS (
        SELECT * FROM matches ORDER BY id
        LIMIT CASE WHEN paged THEN page_limit END OFFSET page_offset
    )
    SELECT jsonb_build_object('product_options', coalesce(jsonb_agg(document ORDER BY id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches)) INTO result FROM page;

    IF paged THEN
        result := result || jsonb_build_object('limit', page_limit, 'offset', page_offset);
    END IF;
    IF term IS NOT NULL THEN result := result || jsonb_build_object('q', term); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_product_options_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('product_option', shop.catalog_option_read(t, rid, true));
$$;

CREATE FUNCTION shop.api_get_product_options_id_values(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('product_option_id', rid, 'product_option_values',
        coalesce(jsonb_agg(v.value || jsonb_build_object('product_option_id', rid)
            ORDER BY v.value->>'value'), '[]'::jsonb), 'count', count(*))
    FROM jsonb_array_elements(shop.catalog_option_read(t, rid, false)->'values') v(value);
$$;

CREATE FUNCTION shop.api_get_product_options_id_values_value(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE entry jsonb;
BEGIN
    SELECT v.value INTO entry
    FROM jsonb_array_elements(shop.catalog_option_read(t, rid, false)->'values') v(value)
    WHERE v.value->>'value' = sub_id;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('product_option_value', entry || jsonb_build_object('product_option_id', rid));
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
        FROM (SELECT d.id, d.entries AS values FROM shop.catalog_option_value_docs(t, product_key) d) o);
END;
$$;

CREATE FUNCTION shop.catalog_option_choice(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT octet_length(value) BETWEEN 1 AND 64 AND btrim(value) <> ''
        AND value COLLATE "C" !~ '[^ -~]' AND value !~ '[/#?%]';
$$;

CREATE FUNCTION shop.catalog_option_validate_ranks(ranks jsonb, offered jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE missing text;
BEGIN
    IF ranks IS NULL THEN RETURN; END IF;
    IF jsonb_typeof(ranks) <> 'object' OR octet_length(ranks::text) > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT key INTO missing FROM jsonb_object_keys(ranks) key WHERE NOT (coalesce(offered, '[]'::jsonb) ? key) LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'Value "%" is assigned a rank but is not defined in the list of values.', missing USING ERRCODE = 'BC426';
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(ranks) r WHERE jsonb_typeof(r.value) <> 'number'
        OR (r.value #>> '{}') !~ '^-?[0-9]{1,10}$') THEN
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
        OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string' OR k !~ '^[a-zA-Z0-9_-]{1,64}$'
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
    IF NOT coalesce((body->>'is_exclusive')::boolean, false) AND EXISTS (
        SELECT FROM shop.catalog_option_defs(t) o WHERE o.document->>'title' = k
          AND NOT (o.document->>'is_exclusive')::boolean) THEN
        RAISE EXCEPTION 'Product option "%" already exists.', k USING ERRCODE = 'BC426';
    END IF;
    IF EXISTS (SELECT FROM shop.catalog_option_defs(t) o WHERE o.id = k) THEN
        k := oid;
    END IF;
    INSERT INTO public.product_option (id, title, is_exclusive, metadata)
    VALUES (oid, t || ':' || (body->>'title'), coalesce((body->>'is_exclusive')::boolean, false),
        jsonb_build_object('tenant', t, 'external_id', k, 'display_title', body->>'title', 'properties',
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
DECLARE next_rank integer;
DECLARE choice jsonb;
DECLARE value_key text;
DECLARE exclusive boolean;
BEGIN
    body := '{"add":[],"remove":[],"update":[],"ranks":{}}'::jsonb || body;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['add', 'remove','ranks','update'] <> '{}'::jsonb
        OR jsonb_typeof(body->'update') <> 'array' OR jsonb_typeof(body->'ranks') <> 'object'
        OR jsonb_typeof(body->'add') IS DISTINCT FROM 'array'
        OR jsonb_typeof(body->'remove') IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(body->'add') > 16 OR jsonb_array_length(body->'remove') > 16
        OR jsonb_array_length(body->'update') > 16
        OR body = '{"add":[],"remove":[],"update":[],"ranks":{}}'::jsonb THEN PERFORM shop.reject(400); END IF;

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
        IF k !~ '^[a-zA-Z0-9_-]{1,64}$' OR k = ANY(adding) THEN PERFORM shop.reject(400); END IF;
        adding := array_append(adding, k);
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(body->'remove') LOOP
        k := entry #>> '{}';
        IF jsonb_typeof(entry) <> 'string' OR k !~ '^[a-zA-Z0-9_-]{1,64}$'
            OR k = ANY(adding) OR k = ANY(removing) THEN PERFORM shop.reject(400); END IF;
        removing := array_append(removing, k);
    END LOOP;

    PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
    PERFORM FROM public.product p WHERE p.id = product_key AND p.metadata->>'external_id' = rid
        AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    FOR entry IN SELECT value FROM jsonb_array_elements(body->'add') LOOP
        fresh := jsonb_typeof(entry) = 'object' AND entry ? 'title';
        SELECT coalesce(max(l.rank),-1)+1 INTO next_rank FROM public.product_product_option l
        WHERE l.product_id=product_key AND l.deleted_at IS NULL;
        IF fresh THEN
            k := shop.catalog_option_create(t, '{"is_exclusive":true}'::jsonb || entry);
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
        INSERT INTO public.product_product_option (id, product_id, product_option_id, rank)
        VALUES (lid, product_key, oid, next_rank);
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

    FOR entry IN SELECT jsonb_array_elements(body->'update') LOOP
        IF jsonb_typeof(entry) <> 'object' OR entry - ARRAY['product_option_id','add','ranks'] <> '{}'
           OR jsonb_typeof(entry->'add') <> 'array' THEN PERFORM shop.reject(400); END IF;
        k := entry->>'product_option_id';
        SELECT l.id,d.internal_id,(d.document->>'is_exclusive')::boolean INTO lid,oid,exclusive
        FROM public.product_product_option l JOIN shop.catalog_option_defs(t) d ON d.internal_id=l.product_option_id
        WHERE l.product_id=product_key AND l.deleted_at IS NULL AND d.id=k;
        IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
        IF NOT exclusive THEN
            RAISE EXCEPTION 'The values of global product options can only be ranked by updating the option itself: [%]',k USING ERRCODE='BC426';
        END IF;
        FOR choice IN SELECT jsonb_array_elements(entry->'add') LOOP
            IF jsonb_typeof(choice->'value') IS DISTINCT FROM 'string' OR choice-'value' <> '{}'
               OR NOT shop.catalog_option_choice(choice->>'value') THEN PERFORM shop.reject(400); END IF;
            value_key := shop.uid('optval_');
            INSERT INTO public.product_option_value(id,option_id,value) VALUES(value_key,oid,choice->>'value');
            INSERT INTO public.product_product_option_value(id,product_product_option_id,product_option_value_id)
            VALUES(shop.uid('pov_'),lid,value_key);
        END LOOP;
        PERFORM shop.catalog_option_validate_ranks(entry->'ranks',(SELECT jsonb_agg(v.value)
            FROM public.product_option_value v WHERE v.option_id=oid AND v.deleted_at IS NULL));
        UPDATE public.product_option_value v SET rank=(entry->'ranks'->>v.value)::integer,updated_at=now()
        WHERE v.option_id=oid AND v.deleted_at IS NULL AND entry->'ranks' ? v.value;
    END LOOP;
    FOR k IN SELECT jsonb_object_keys(body->'ranks') LOOP
        IF jsonb_typeof(body->'ranks'->k) <> 'number' OR body->'ranks'->>k !~ '^[0-9]{1,9}$' THEN PERFORM shop.reject(400); END IF;
        UPDATE public.product_product_option l SET rank=(body->'ranks'->>k)::integer,updated_at=now()
        FROM shop.catalog_option_defs(t) d WHERE l.product_id=product_key AND l.deleted_at IS NULL
          AND l.product_option_id=d.internal_id AND d.document->>'title'=k;
        IF NOT FOUND THEN RAISE EXCEPTION 'Cannot rank product options that aren''t linked to the product: [%]',k USING ERRCODE='BC426'; END IF;
    END LOOP;
    RETURN shop.catalog_product_detail(t,rid,'{}');
END;
$$;

-- Shared usage test: product links, legacy variant option keys and variant value rows alike
-- mean other catalog documents already depend on this option.
CREATE FUNCTION shop.catalog_option_in_use(t text, oid text, k text) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (SELECT FROM public.product_product_option l WHERE l.product_option_id = oid
            AND l.deleted_at IS NULL)
        OR EXISTS (SELECT FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
            WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
              AND v.metadata->'options' ? k
        ) OR EXISTS (SELECT FROM public.product_option_value v JOIN public.product_variant_option l ON l.option_value_id = v.id
            JOIN public.product_variant variant ON variant.id = l.variant_id
            WHERE v.option_id = oid AND v.deleted_at IS NULL AND variant.deleted_at IS NULL
        );
$$;

CREATE FUNCTION shop.catalog_option_revise(t text, k text, old_value text, removing boolean, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE oid text;
DECLARE stored_exclusive boolean;
DECLARE vid text;
DECLARE next_value text;
BEGIN
    IF k !~ '^[a-zA-Z0-9_-]{1,64}$'
        OR (old_value <> '' AND NOT shop.catalog_option_choice(old_value))
        OR (NOT removing AND (jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
            OR jsonb_typeof(body->'metadata') NOT IN ('object', 'null')
            OR octet_length((body->'metadata')::text) > 1024)) THEN PERFORM shop.reject(400); END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
    SELECT o.id, o.is_exclusive INTO oid, stored_exclusive FROM public.product_option o
    WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = t AND o.metadata->>'external_id' = k
    FOR NO KEY UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product option with id "%" not found', k USING ERRCODE = 'BC427';
    END IF;

    IF old_value = '' THEN
        IF removing THEN
            IF shop.catalog_option_in_use(t, oid, k) THEN PERFORM shop.reject(409); END IF;
            UPDATE public.product_option SET deleted_at = now(), updated_at = now() WHERE id = oid;
            UPDATE public.product_option_value SET deleted_at = now(), updated_at = now()
            WHERE option_id = oid AND deleted_at IS NULL;
        ELSE
            IF body - ARRAY['is_exclusive','metadata','ranks'] <> '{}'::jsonb
                OR jsonb_typeof(body->'is_exclusive') <> 'boolean' THEN PERFORM shop.reject(400); END IF;
            IF coalesce((body->>'is_exclusive')::boolean, false) AND NOT stored_exclusive THEN
                RAISE EXCEPTION 'Cannot change product option: % from global to exclusive.', k USING ERRCODE = 'BC426';
            END IF;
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
GRANT UPDATE (rank) ON public.product_product_option TO shop;
GRANT UPDATE (updated_at, deleted_at) ON public.product_product_option,
    public.product_product_option_value TO shop;
