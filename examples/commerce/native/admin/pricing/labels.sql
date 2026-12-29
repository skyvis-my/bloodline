-- Medusa's active uniqueness key is (entity, property). Scope the stored entity
-- so each tenant can label the same property. The API projects the original name.
CREATE FUNCTION shop.pricing_labels_scope(t text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT length(t)::text || ':' || t || ':';
$$;

CREATE FUNCTION shop.pricing_labels_document(t text, label_row public.property_label) RETURNS jsonb
LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', label_row.id, 'entity', substring(label_row.entity, length(shop.pricing_labels_scope(t)) + 1),
        'property', label_row.property, 'label', label_row.label, 'description', label_row.description,
        'created_at', label_row.created_at, 'updated_at', label_row.updated_at);
$$;

CREATE FUNCTION shop.pricing_labels_name(value text, dotted boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT octet_length(value) BETWEEN 1 AND 64 AND
        value COLLATE "C" ~ CASE WHEN dotted THEN '^[a-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$'
            ELSE '^[a-z][A-Za-z0-9_]*$' END;
$$;

CREATE FUNCTION shop.pricing_labels_id(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT value COLLATE "C" ~ '^plabel_[0-9a-f]{32}$';
$$;

CREATE FUNCTION shop.pricing_labels_validate(body jsonb, filing boolean) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF coalesce(jsonb_typeof(body), '') <> 'object' THEN PERFORM shop.reject(400); END IF;
    IF filing THEN
        IF body - ARRAY['entity', 'property', 'label', 'description'] <> '{}'::jsonb
            OR jsonb_typeof(body->'entity') IS DISTINCT FROM 'string'
            OR jsonb_typeof(body->'property') IS DISTINCT FROM 'string'
            OR NOT shop.pricing_labels_name(body->>'entity', false)
            OR NOT shop.pricing_labels_name(body->>'property', true)
            OR NOT body ? 'label' THEN
            PERFORM shop.reject(400);
        END IF;
    ELSIF body - ARRAY['label', 'description'] <> '{}'::jsonb OR body = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'label' AND (jsonb_typeof(body->'label') <> 'string'
        OR btrim(body->>'label') = '' OR octet_length(body->>'label') > 512
        OR (body->>'label') COLLATE "C" ~ '[[:cntrl:]]') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'description' AND (jsonb_typeof(body->'description') NOT IN ('string', 'null')
        OR octet_length(body->>'description') > 1024
        OR (body->>'description') COLLATE "C" ~ '[[:cntrl:]]') THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.pricing_labels_lock(t text) RETURNS void
LANGUAGE sql VOLATILE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.property_label', t)::text, 0));
$$;

CREATE FUNCTION shop.pricing_labels_create(t text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE saved public.property_label;
BEGIN
    INSERT INTO public.property_label (id, entity, property, label, description)
    VALUES (shop.uid('plabel_'), shop.pricing_labels_scope(t) || (body->>'entity'),
        body->>'property', body->>'label', body->>'description')
    ON CONFLICT (entity, property) WHERE deleted_at IS NULL DO NOTHING
    RETURNING * INTO saved;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN shop.pricing_labels_document(t, saved);
END;
$$;

CREATE FUNCTION shop.pricing_labels_update(t text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    scope text := shop.pricing_labels_scope(t);
    saved public.property_label;
BEGIN
    UPDATE public.property_label l
    SET label = coalesce(body->>'label', l.label),
        description = CASE WHEN body ? 'description' THEN body->>'description' ELSE l.description END,
        updated_at = CURRENT_TIMESTAMP
    WHERE l.id = rid AND starts_with(l.entity, scope) AND l.deleted_at IS NULL
    RETURNING * INTO saved;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.pricing_labels_document(t, saved);
END;
$$;

CREATE FUNCTION shop.pricing_labels_delete(t text, rid text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE scope text := shop.pricing_labels_scope(t);
BEGIN
    UPDATE public.property_label l SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE l.id = rid AND starts_with(l.entity, scope) AND l.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', rid, 'object', 'property_label', 'deleted', true);
END;
$$;

CREATE FUNCTION shop.api_labelsadmin_get_property_labels(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    scope text := shop.pricing_labels_scope(t);
    entity_filter text := body->>'entity';
    property_filter text := body->>'property';
    term text := body->>'q';
    pattern text;
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF coalesce(jsonb_typeof(body), '') <> 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['entity', 'property', 'q', 'limit', 'offset'] <> '{}'::jsonb
        OR EXISTS (SELECT 1 FROM jsonb_each(body) f WHERE jsonb_typeof(f.value) <> 'string')
        OR (entity_filter IS NOT NULL AND NOT shop.pricing_labels_name(entity_filter, false))
        OR (property_filter IS NOT NULL AND NOT shop.pricing_labels_name(property_filter, true))
        OR term = '' OR octet_length(term) > 64 OR btrim(term) <> term
        OR term COLLATE "C" ~ '[[:cntrl:]]'
        OR coalesce(body->>'limit', '100') COLLATE "C" !~ '^[0-9]{1,7}$'
        OR coalesce(body->>'offset', '0') COLLATE "C" !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce(body->>'limit', '100')::integer;
    page_offset := coalesce(body->>'offset', '0')::integer;
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;
    pattern := '%' || replace(replace(replace(term, '!', '!!'), '%', '!%'), '_', '!_') || '%';

    WITH filtered AS (
        SELECT l FROM public.property_label l
        WHERE starts_with(l.entity, scope) AND l.deleted_at IS NULL
            AND (entity_filter IS NULL OR l.entity = scope || entity_filter)
            AND (property_filter IS NULL OR l.property = property_filter)
            AND (term IS NULL OR l.label ILIKE pattern ESCAPE '!' OR l.description ILIKE pattern ESCAPE '!')
    ), paged AS (
        SELECT l FROM filtered ORDER BY (l).created_at, (l).id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'property_labels', coalesce(jsonb_agg(shop.pricing_labels_document(t, l)
            ORDER BY (l).created_at, (l).id), '[]'::jsonb),
        'count', (SELECT count(*) FROM filtered), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM paged;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_labelsadmin_get_property_labels_id(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE saved public.property_label;
BEGIN
    IF NOT coalesce(shop.pricing_labels_id(rid), false) THEN PERFORM shop.reject(400); END IF;
    SELECT l.* INTO saved FROM public.property_label l
    WHERE l.id = rid AND starts_with(l.entity, shop.pricing_labels_scope(t)) AND l.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('property_label', shop.pricing_labels_document(t, saved));
END;
$$;

CREATE FUNCTION shop.api_labelsadmin_post_property_labels(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.pricing_labels_validate(body, true);
    PERFORM shop.pricing_labels_lock(t);
    RETURN jsonb_build_object('property_label', shop.pricing_labels_create(t, body));
END;
$$;

CREATE FUNCTION shop.api_labelsadmin_post_property_labels_id(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT coalesce(shop.pricing_labels_id(rid), false) THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.pricing_labels_validate(body, false);
    PERFORM shop.pricing_labels_lock(t);
    RETURN jsonb_build_object('property_label', shop.pricing_labels_update(t, rid, body));
END;
$$;

CREATE FUNCTION shop.api_labelsadmin_delete_property_labels_id(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT coalesce(shop.pricing_labels_id(rid), false) THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.pricing_labels_lock(t);
    RETURN shop.pricing_labels_delete(t, rid);
END;
$$;

CREATE FUNCTION shop.api_labelsadmin_post_property_labels_batch(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    creates jsonb := coalesce(body->'create', '[]'::jsonb);
    updates jsonb := coalesce(body->'update', '[]'::jsonb);
    deletes jsonb := coalesce(body->'delete', '[]'::jsonb);
    entry jsonb;
    batch_key text;
    seen_pairs text[] := ARRAY[]::text[];
    seen_ids text[] := ARRAY[]::text[];
    created jsonb := '[]'::jsonb;
    updated jsonb := '[]'::jsonb;
    deleted jsonb := '[]'::jsonb;
BEGIN
    IF coalesce(jsonb_typeof(body), '') <> 'object' THEN PERFORM shop.reject(400); END IF;
    IF body = '{}'::jsonb OR body - ARRAY['create', 'update', 'delete'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    FOR entry IN SELECT value FROM jsonb_each(body) LOOP
        IF jsonb_typeof(entry) <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(entry) NOT BETWEEN 1 AND 32 THEN PERFORM shop.reject(400); END IF;
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(creates) LOOP
        PERFORM shop.pricing_labels_validate(entry, true);
        batch_key := (entry->>'entity') || '-' || (entry->>'property');
        IF batch_key = ANY(seen_pairs) THEN PERFORM shop.reject(400); END IF;
        seen_pairs := array_append(seen_pairs, batch_key);
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(updates) LOOP
        IF jsonb_typeof(entry) <> 'object' THEN PERFORM shop.reject(400); END IF;
        batch_key := entry->>'id';
        IF NOT coalesce(shop.pricing_labels_id(batch_key), false) OR batch_key = ANY(seen_ids) THEN
            PERFORM shop.reject(400);
        END IF;
        PERFORM shop.pricing_labels_validate(entry - 'id', false);
        seen_ids := array_append(seen_ids, batch_key);
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(deletes) LOOP
        batch_key := entry #>> '{}';
        IF jsonb_typeof(entry) <> 'string' OR NOT coalesce(shop.pricing_labels_id(batch_key), false)
            OR batch_key = ANY(seen_ids) THEN
            PERFORM shop.reject(400);
        END IF;
        seen_ids := array_append(seen_ids, batch_key);
    END LOOP;

    PERFORM shop.pricing_labels_lock(t);
    FOR batch_key IN SELECT value FROM jsonb_array_elements_text(deletes) ORDER BY value LOOP
        deleted := deleted || jsonb_build_array(shop.pricing_labels_delete(t, batch_key));
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(updates) LOOP
        updated := updated || jsonb_build_array(shop.pricing_labels_update(t, entry->>'id', entry - 'id'));
    END LOOP;
    FOR entry IN SELECT value FROM jsonb_array_elements(creates) LOOP
        created := created || jsonb_build_array(shop.pricing_labels_create(t, entry));
    END LOOP;
    SELECT coalesce(jsonb_agg(value ORDER BY value->>'id'), '[]'::jsonb)
    INTO updated FROM jsonb_array_elements(updated);
    SELECT coalesce(jsonb_agg(value ORDER BY value->>'id'), '[]'::jsonb)
    INTO created FROM jsonb_array_elements(created);
    RETURN jsonb_build_object('created', created, 'updated', updated, 'deleted', deleted);
END;
$$;

GRANT SELECT ON public.property_label TO shop;
GRANT INSERT (id, entity, property, label, description),
    UPDATE (label, description, updated_at, deleted_at) ON public.property_label TO shop;
