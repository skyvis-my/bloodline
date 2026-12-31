GRANT SELECT, INSERT ON public.translation TO shop;
GRANT UPDATE (locale_code, translations, translated_field_count, updated_at, deleted_at)
    ON public.translation TO shop;

CREATE FUNCTION shop.pricing_translations_locale(code text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF code IS NULL OR code COLLATE "C" !~ '^[a-zA-Z]{2,3}(-[a-zA-Z]{2}|-[0-9]{3})?$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN lower(split_part(code COLLATE "C", '-', 1)) ||
        upper(substr(code COLLATE "C", length(split_part(code, '-', 1)) + 1));
END $$;

CREATE FUNCTION shop.pricing_translations_address(kind text, item text, loc text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT 'trans_' || kind || '-' || item || '--' || lower(loc COLLATE "C");
$$;

CREATE FUNCTION shop.pricing_translations_group(rid text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT parts FROM (SELECT regexp_match(rid COLLATE "C",
        '^trans_([a-z][a-z0-9_]{0,31})-([a-z0-9_][a-z0-9_-]{0,63})--([a-zA-Z]{2,3}(?:-[a-zA-Z]{2}|-[0-9]{3})?)$') AS parts) parsed
    WHERE length(rid) <= 96 AND position('--' IN parts[2]) = 0;
$$;

-- Legacy scalar endpoints also address one member of a grouped Medusa record.
CREATE FUNCTION shop.pricing_translations_scalar_key(rid text, loc text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN parts IS NULL OR position('--' IN parts[2]) > 0
        THEN ARRAY['bloodline_text', '~' || rid, 'value'] ELSE parts END
    FROM (SELECT regexp_match(rid COLLATE "C",
        '^([a-z][a-z0-9_]{0,31})-([a-z0-9_][a-z0-9_-]{0,63})-([a-z][a-z0-9_]{0,31})-' ||
        lower(loc COLLATE "C") || '$') AS parts) parsed;
$$;

CREATE FUNCTION shop.pricing_translations_scalar_doc(row_data public.translation, rid text, member text) RETURNS jsonb
LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', rid, 'locale', row_data.locale_code,
        'value', row_data.translations->member, 'created_at', row_data.created_at,
        'updated_at', row_data.updated_at);
$$;

CREATE FUNCTION shop.pricing_translations_group_doc(row_data public.translation, item text) RETURNS jsonb
LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', shop.pricing_translations_address(row_data.reference, item, row_data.locale_code),
        'reference', row_data.reference, 'reference_id', item,
        'locale_code', row_data.locale_code, 'translations', row_data.translations,
        'created_at', row_data.created_at, 'updated_at', row_data.updated_at);
$$;

CREATE FUNCTION shop.pricing_translations_find_scalar(t text, rid text, OUT row_data public.translation, OUT member text)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    suffix text;
    parts text[];
BEGIN
    SELECT * INTO row_data FROM public.translation AS tr
        WHERE tr.reference_id = shop.pid(t, '~' || rid) AND tr.reference = 'bloodline_text'
            AND tr.deleted_at IS NULL;
    IF FOUND THEN
        member := 'value';
        RETURN;
    END IF;
    FOR suffix IN SELECT candidate FROM (VALUES
        ((regexp_match(rid COLLATE "C", '-([a-z]{2,3}-(?:[a-z]{2}|[0-9]{3}))$'))[1]),
        ((regexp_match(rid COLLATE "C", '-([a-z]{2,3})$'))[1])
    ) AS candidates(candidate) WHERE candidate IS NOT NULL
    LOOP
        parts := shop.pricing_translations_scalar_key(rid, suffix);
        IF parts[3] = 'value' AND left(parts[2], 1) = '~' THEN CONTINUE; END IF;
        SELECT * INTO row_data FROM public.translation AS tr
            WHERE tr.reference_id = shop.pid(t, parts[2]) AND tr.reference = parts[1]
                AND tr.locale_code = shop.pricing_translations_locale(suffix)
                AND tr.translations ? parts[3] AND tr.deleted_at IS NULL;
        IF FOUND THEN
            member := parts[3];
            RETURN;
        END IF;
    END LOOP;
END $$;

CREATE FUNCTION shop.pricing_translations_check_scalar(body jsonb, has_id boolean) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - (CASE WHEN has_id THEN ARRAY['id', 'locale', 'value'] ELSE ARRAY['locale', 'value'] END) <> '{}'
        OR jsonb_typeof(body->'locale') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'value') IS DISTINCT FROM 'string'
        OR body->>'value' COLLATE "C" !~ '[^[:space:]]'
        OR octet_length(body->>'value') > 1024
        OR (has_id AND (jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
            OR body->>'id' COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
            OR body->>'id' IN ('-', '_')))
    THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.pricing_translations_locale(body->>'locale');
END $$;

CREATE FUNCTION shop.pricing_translations_put(t text, kind text, item text, loc text, words jsonb, append boolean)
RETURNS public.translation LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    row_data public.translation;
    internal_ref text := shop.pid(t, item);
BEGIN
    SELECT * INTO row_data FROM public.translation AS tr
        WHERE tr.reference_id = internal_ref AND tr.locale_code = loc AND tr.deleted_at IS NULL
        FOR UPDATE;
    IF FOUND THEN
        IF row_data.reference <> kind OR NOT append OR EXISTS (
            SELECT FROM jsonb_object_keys(words) AS key WHERE row_data.translations ? key
        ) THEN
            PERFORM shop.reject(409);
        END IF;
        words := row_data.translations || words;
        UPDATE public.translation AS tr SET translations = words, updated_at = now(),
            translated_field_count = (SELECT count(*) FROM jsonb_object_keys(words))
            WHERE tr.id = row_data.id RETURNING * INTO row_data;
    ELSE
        INSERT INTO public.translation (id, reference_id, reference, locale_code, translations, translated_field_count)
        VALUES (shop.uid('trans_'), internal_ref, kind, loc, words, (SELECT count(*) FROM jsonb_object_keys(words)))
        RETURNING * INTO row_data;
    END IF;
    RETURN row_data;
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
END $$;

CREATE FUNCTION shop.pricing_translations_remove(row_data public.translation, member text) RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    WITH remaining AS (
        SELECT tr.id, CASE WHEN member IS NULL THEN '{}'::jsonb ELSE tr.translations - member END AS words
        FROM public.translation AS tr WHERE tr.id = row_data.id AND tr.deleted_at IS NULL
    )
    UPDATE public.translation AS tr SET
        translations = CASE WHEN surviving.words = '{}' THEN tr.translations ELSE surviving.words END,
        translated_field_count = CASE WHEN surviving.words = '{}' THEN tr.translated_field_count
            ELSE (SELECT count(*) FROM jsonb_object_keys(surviving.words)) END,
        deleted_at = CASE WHEN surviving.words = '{}' THEN now() ELSE NULL END,
        updated_at = now()
    FROM remaining AS surviving WHERE tr.id = surviving.id;
$$;

CREATE FUNCTION shop.pricing_translations_write_scalar(t text, rid text, body jsonb, mode text) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    current_row public.translation;
    saved_row public.translation;
    found_entry record;
    parts text[];
    loc text;
    words jsonb;
BEGIN
    PERFORM shop.pricing_translations_check_scalar(body, mode <> 'update');
    loc := shop.pricing_translations_locale(body->>'locale');
    parts := shop.pricing_translations_scalar_key(rid, loc);
    words := jsonb_build_object(parts[3], body->'value');
    SELECT * INTO found_entry FROM shop.pricing_translations_find_scalar(t, rid);
    current_row := found_entry.row_data;
    IF mode = 'create' AND current_row.id IS NOT NULL THEN PERFORM shop.reject(409); END IF;
    IF mode = 'update' AND current_row.id IS NULL THEN PERFORM shop.reject(404); END IF;

    IF current_row.id IS NOT NULL AND current_row.reference_id = shop.pid(t, parts[2])
        AND (current_row.locale_code = loc OR left(parts[2], 1) = '~') THEN
        UPDATE public.translation SET locale_code = loc, translations = translations || words, updated_at = now()
            WHERE id = current_row.id RETURNING * INTO saved_row;
    ELSE
        IF current_row.id IS NOT NULL THEN PERFORM shop.pricing_translations_remove(current_row, found_entry.member); END IF;
        saved_row := shop.pricing_translations_put(t, parts[1], parts[2], loc, words, true);
    END IF;
    RETURN shop.pricing_translations_scalar_doc(saved_row, rid, parts[3]);
END $$;

CREATE FUNCTION shop.pricing_translations_filters(body jsonb, member text, grammar text) RETURNS text[]
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    supplied jsonb := body->member;
    values_seen text[] := ARRAY[]::text[];
    entry jsonb;
    value text;
BEGIN
    IF supplied IS NULL THEN RETURN values_seen; END IF;
    IF jsonb_typeof(supplied) = 'string' THEN supplied := jsonb_build_array(supplied); END IF;
    IF jsonb_typeof(supplied) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(supplied) NOT BETWEEN 1 AND 8 THEN PERFORM shop.reject(400); END IF;
    FOR entry IN SELECT * FROM jsonb_array_elements(supplied) LOOP
        value := entry #>> '{}';
        IF jsonb_typeof(entry) <> 'string' OR (grammar IS NOT NULL AND
            (value COLLATE "C" !~ grammar OR position('--' IN value) > 0)) THEN PERFORM shop.reject(400); END IF;
        IF grammar IS NULL THEN value := shop.pricing_translations_locale(value); END IF;
        IF value = ANY(values_seen) THEN PERFORM shop.reject(400); END IF;
        values_seen := array_append(values_seen, value);
    END LOOP;
    RETURN values_seen;
END $$;

CREATE FUNCTION shop.api_get_translations(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    term text := coalesce(body->>'q', '');
    take_text text := coalesce(body->>'limit', '20');
    skip_text text := coalesce(body->>'offset', '0');
    take_count integer;
    skip_count integer;
    kinds text[];
    items text[];
    locales text[];
    result jsonb;
BEGIN
    IF body - ARRAY['q', 'limit', 'offset', 'reference', 'reference_id', 'locale_code'] <> '{}'
        OR (body ? 'q' AND (jsonb_typeof(body->'q') <> 'string' OR octet_length(term) NOT BETWEEN 1 AND 64))
        OR take_text COLLATE "C" !~ '^[0-9]{1,7}$' OR skip_text COLLATE "C" !~ '^[0-9]{1,7}$'
    THEN PERFORM shop.reject(400); END IF;
    take_count := take_text::integer;
    skip_count := skip_text::integer;
    IF take_count NOT BETWEEN 1 AND 100 OR skip_count > 10000 THEN PERFORM shop.reject(400); END IF;
    kinds := shop.pricing_translations_filters(body, 'reference', '^[a-z][a-z0-9_]{0,31}$');
    items := shop.pricing_translations_filters(body, 'reference_id', '^[a-z0-9_][a-z0-9_-]{0,63}$');
    locales := shop.pricing_translations_filters(body, 'locale_code', NULL);
    IF cardinality(kinds) + cardinality(items) + cardinality(locales) +
        (SELECT count(*) FROM jsonb_object_keys(body - ARRAY['reference', 'reference_id', 'locale_code'])) > 10
    THEN PERFORM shop.reject(400); END IF;

    WITH owned AS (
        SELECT tr AS row_data,
            CASE WHEN t = 'demo' THEN tr.reference_id ELSE substr(tr.reference_id, length(t) + 2) END AS item,
            tr.reference AS kind, tr.locale_code AS loc
        FROM public.translation AS tr WHERE tr.deleted_at IS NULL
          AND ((t = 'demo' AND strpos(tr.reference_id, ':') = 0)
            OR (t <> 'demo' AND starts_with(tr.reference_id, t || ':')))
          AND (kinds = '{}' OR tr.reference = ANY(kinds))
          AND (locales = '{}' OR tr.locale_code = ANY(locales))
          AND (term = '' OR tr.translations::text ILIKE '%' || term || '%')
    ), matched AS (
        SELECT * FROM owned WHERE item COLLATE "C" ~ '^[a-z0-9_][a-z0-9_-]{0,63}$'
            AND position('--' IN item) = 0 AND (items = '{}' OR item = ANY(items))
    ), page AS (
        SELECT * FROM matched ORDER BY kind, item, loc LIMIT take_count OFFSET skip_count
    )
    SELECT jsonb_build_object('translations', coalesce((SELECT jsonb_agg(
                shop.pricing_translations_group_doc(row_data, item) ORDER BY kind, item, loc) FROM page), '[]'),
            'count', (SELECT count(*) FROM matched), 'limit', take_count, 'offset', skip_count)
        INTO result;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_get_translations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    parts text[] := shop.pricing_translations_group(rid);
    row_data public.translation;
    found_entry record;
    result jsonb;
BEGIN
    IF parts IS NOT NULL THEN
        SELECT * INTO row_data FROM public.translation AS tr WHERE tr.reference = parts[1]
            AND tr.reference_id = shop.pid(t, parts[2]) AND tr.locale_code = shop.pricing_translations_locale(parts[3])
            AND tr.deleted_at IS NULL;
        result := shop.pricing_translations_group_doc(row_data, parts[2]);
    ELSE
        SELECT * INTO found_entry FROM shop.pricing_translations_find_scalar(t, rid);
        row_data := found_entry.row_data;
        result := shop.pricing_translations_scalar_doc(row_data, rid, found_entry.member);
    END IF;
    IF row_data.id IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('translation', result);
END $$;

CREATE FUNCTION shop.api_post_translations(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.translation', t)::text, 0));
    RETURN jsonb_build_object('translation', shop.pricing_translations_write_scalar(t, body->>'id', body, 'create'));
END $$;

CREATE FUNCTION shop.api_post_translations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.translation', t)::text, 0));
    RETURN jsonb_build_object('translation', shop.pricing_translations_write_scalar(t, rid, body, 'update'));
END $$;

CREATE FUNCTION shop.api_delete_translations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    found_entry record;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.translation', t)::text, 0));
    SELECT * INTO found_entry FROM shop.pricing_translations_find_scalar(t, rid);
    IF (found_entry.row_data).id IS NULL THEN PERFORM shop.reject(404); END IF;
    PERFORM shop.pricing_translations_remove(found_entry.row_data, found_entry.member);
    RETURN jsonb_build_object('translation', jsonb_build_object('id', rid, 'deleted', true));
END $$;

CREATE FUNCTION shop.pricing_translations_check_group(kind text, item text, loc text, words jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF kind IS NULL OR kind COLLATE "C" !~ '^[a-z][a-z0-9_]{0,31}$'
        OR item IS NULL OR item COLLATE "C" !~ '^[a-z0-9_][a-z0-9_-]{0,63}$'
        OR position('--' IN item) > 0 OR jsonb_typeof(words) IS DISTINCT FROM 'object'
    THEN PERFORM shop.reject(400); END IF;
    IF (SELECT count(*) FROM jsonb_object_keys(words)) NOT BETWEEN 1 AND 8 OR EXISTS (
        SELECT FROM jsonb_each(words) AS entry(key, value)
        WHERE key COLLATE "C" !~ '^[a-z][a-z0-9_]{0,31}$'
            OR length(shop.pricing_translations_address(kind, item, loc)) > 96
            OR jsonb_typeof(value) <> 'string' OR (value #>> '{}') COLLATE "C" !~ '[^[:space:]]'
            OR octet_length(value #>> '{}') > 1024
    ) THEN PERFORM shop.reject(400); END IF;
END $$;

CREATE FUNCTION shop.pricing_translations_group_row(t text, parts text[]) RETURNS public.translation
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT tr FROM public.translation AS tr WHERE tr.reference = parts[1]
        AND tr.reference_id = shop.pid(t, parts[2]) AND tr.locale_code = shop.pricing_translations_locale(parts[3])
        AND tr.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.api_post_translations_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry jsonb;
    lane text;
    lane_size integer := 0;
    id_set text[] := ARRAY[]::text[];
    targets text[] := ARRAY[]::text[];
    retire_ids text[] := ARRAY[]::text[];
    planned jsonb := '[]';
    created jsonb := '[]';
    updated jsonb := '[]';
    deleted jsonb := '[]';
    old_row public.translation;
    saved_row public.translation;
    parts text[];
    kind text;
    item text;
    loc text;
    words jsonb;
    handle text;
    old_handle text;
    in_place boolean;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.translation', t)::text, 0));

    IF body ? 'translations' THEN
        IF body - 'translations' <> '{}' OR jsonb_typeof(body->'translations') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'translations') NOT BETWEEN 1 AND 32 THEN PERFORM shop.reject(400); END IF;
        FOR entry IN SELECT value FROM jsonb_array_elements(body->'translations') ORDER BY value->>'id' LOOP
            PERFORM shop.pricing_translations_check_scalar(entry, true);
            handle := entry->>'id';
            IF handle = ANY(id_set) THEN PERFORM shop.reject(400); END IF;
            id_set := array_append(id_set, handle);
            updated := updated || jsonb_build_array(shop.pricing_translations_write_scalar(t, handle, entry, 'upsert'));
        END LOOP;
        RETURN jsonb_build_object('translations', updated);
    END IF;
    IF body - ARRAY['create', 'update', 'delete'] <> '{}' THEN PERFORM shop.reject(400); END IF;
    FOR lane IN SELECT jsonb_object_keys(body) LOOP
        IF jsonb_typeof(body->lane) <> 'array' THEN PERFORM shop.reject(400); END IF;
        lane_size := lane_size + jsonb_array_length(body->lane);
    END LOOP;
    IF lane_size > 32 THEN PERFORM shop.reject(400); END IF;

    FOR entry IN SELECT * FROM jsonb_array_elements(coalesce(body->'delete', '[]')) LOOP
        IF jsonb_typeof(entry) <> 'string' THEN PERFORM shop.reject(400); END IF;
        parts := shop.pricing_translations_group(entry #>> '{}');
        IF parts IS NULL THEN PERFORM shop.reject(400); END IF;
        handle := shop.pricing_translations_address(parts[1], parts[2], parts[3]);
        IF handle = ANY(id_set) THEN PERFORM shop.reject(400); END IF;
        id_set := array_append(id_set, handle);
        deleted := deleted || jsonb_build_array(handle);
        old_row := shop.pricing_translations_group_row(t, parts);
        IF old_row.id IS NOT NULL THEN retire_ids := array_append(retire_ids, old_row.id); END IF;
    END LOOP;

    FOR lane IN SELECT unnest(ARRAY['create', 'update']) LOOP
        FOR entry IN SELECT * FROM jsonb_array_elements(coalesce(body->lane, '[]')) LOOP
            IF jsonb_typeof(entry) <> 'object' OR entry - ARRAY[
                'id', 'reference', 'reference_id', 'locale_code', 'translations'] <> '{}'
            THEN PERFORM shop.reject(400); END IF;
            parts := ARRAY[]::text[];
            old_row := NULL;
            old_handle := NULL;
            IF lane = 'update' THEN
                parts := shop.pricing_translations_group(entry->>'id');
                IF jsonb_typeof(entry->'id') IS DISTINCT FROM 'string' OR parts IS NULL THEN PERFORM shop.reject(400); END IF;
                old_handle := shop.pricing_translations_address(parts[1], parts[2], parts[3]);
                IF old_handle = ANY(id_set) THEN PERFORM shop.reject(400); END IF;
                id_set := array_append(id_set, old_handle);
                old_row := shop.pricing_translations_group_row(t, parts);
                IF old_row.id IS NULL THEN PERFORM shop.reject(404); END IF;
                IF (SELECT count(*) FROM jsonb_object_keys(old_row.translations)) > 8 THEN PERFORM shop.reject(400); END IF;
            ELSIF entry ? 'id' THEN
                PERFORM shop.reject(400);
            END IF;
            IF EXISTS (SELECT FROM jsonb_each(entry) AS field
                       WHERE field.key IN ('reference', 'reference_id', 'locale_code')
                           AND jsonb_typeof(field.value) <> 'string')
            THEN PERFORM shop.reject(400); END IF;

            kind := coalesce(entry->>'reference', parts[1]);
            item := coalesce(entry->>'reference_id', parts[2]);
            loc := shop.pricing_translations_locale(coalesce(entry->>'locale_code', parts[3]));
            words := coalesce(entry->'translations', old_row.translations);
            PERFORM shop.pricing_translations_check_group(kind, item, loc, words);
            handle := shop.pricing_translations_address(kind, item, loc);
            IF handle = ANY(targets) THEN PERFORM shop.reject(400); END IF;
            targets := array_append(targets, handle);
            IF old_handle <> handle THEN retire_ids := array_append(retire_ids, old_row.id); END IF;
            planned := planned || jsonb_build_array(jsonb_build_object(
                'lane', lane, 'kind', kind, 'item', item, 'locale', loc, 'words', words,
                'handle', handle, 'old_id', old_row.id, 'in_place', old_handle = handle));
        END LOOP;
    END LOOP;

    UPDATE public.translation AS tr SET deleted_at = now(), updated_at = now()
        WHERE tr.id = ANY(retire_ids) AND tr.deleted_at IS NULL;
    FOR entry IN SELECT value FROM jsonb_array_elements(planned) ORDER BY value->>'handle' LOOP
        kind := entry->>'kind';
        item := entry->>'item';
        loc := entry->>'locale';
        words := entry->'words';
        in_place := coalesce((entry->>'in_place')::boolean, false);
        IF EXISTS (
            SELECT FROM jsonb_object_keys(words) AS field
            JOIN public.translation AS tr ON tr.reference_id = shop.pid(t,
                '~' || kind || '-' || item || '-' || field || '-' || lower(loc COLLATE "C"))
                AND tr.reference = 'bloodline_text' AND tr.deleted_at IS NULL
        ) THEN PERFORM shop.reject(409); END IF;
        IF in_place THEN
            UPDATE public.translation AS tr SET translations = words,
                updated_at = CASE WHEN tr.translations <> words THEN now() ELSE tr.updated_at END,
                translated_field_count = (SELECT count(*) FROM jsonb_object_keys(words))
                WHERE tr.id = entry->>'old_id' RETURNING * INTO saved_row;
        ELSE
            saved_row := shop.pricing_translations_put(t, kind, item, loc, words, true);
            saved_row.translations := words;
        END IF;
        IF entry->>'lane' = 'create' THEN
            created := created || jsonb_build_array(shop.pricing_translations_group_doc(saved_row, item));
        ELSE
            updated := updated || jsonb_build_array(shop.pricing_translations_group_doc(saved_row, item));
        END IF;
    END LOOP;
    RETURN jsonb_build_object('created', created, 'updated', updated,
        'deleted', jsonb_build_object('ids', deleted, 'object', 'translation', 'deleted', true));
END $$;
