BEGIN;

-- Notes are tenant-wide, so reserve a virtual preference owner that cannot
-- overlap a Medusa user ID. Each note retains its own row and unique key.
CREATE FUNCTION shop.edits_note_document(n public.user_preference) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', n.key, 'author', n.value->>'author',
        'content', n.value->>'content', 'created_at', n.created_at, 'updated_at', n.updated_at);
$$;

CREATE FUNCTION shop.edits_note_input(body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    allowed text[] := ARRAY['author', 'content'];
    author text;
    content text;
    whitespace constant text := U&'\0009\000A\000B\000C\000D\0020\0085\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF creating THEN
        allowed := allowed || ARRAY['id'];
        IF jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
            OR (body->>'id') COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
            OR body->>'id' IN ('-', '_') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF body - allowed <> '{}'::jsonb
        OR jsonb_typeof(body->'author') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'content') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    author := btrim(body->>'author', whitespace);
    content := btrim(body->>'content', whitespace);
    IF author = '' OR content = '' OR octet_length(body->>'author') > 256
        OR octet_length(body->>'content') > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN jsonb_build_object('author', author, 'content', content);
END;
$$;

CREATE FUNCTION shop.api_get_notes(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    SELECT jsonb_build_object('notes', coalesce(
        jsonb_agg(shop.edits_note_document(n.note) ORDER BY n.created_at DESC, n.key DESC), '[]'::jsonb))
    FROM (
        SELECT p AS note, p.created_at, p.key FROM public.user_preference p
        WHERE p.user_id = ('shop.notes:' || t) AND p.deleted_at IS NULL
        ORDER BY p.created_at DESC, p.key DESC LIMIT 100
    ) AS n;
$$;

CREATE FUNCTION shop.api_get_notes_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE note public.user_preference;
BEGIN
    SELECT p.* INTO note FROM public.user_preference p
    WHERE p.user_id = ('shop.notes:' || t) AND p.key = rid AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('note', shop.edits_note_document(note));
END;
$$;

CREATE FUNCTION shop.api_post_notes(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    value_to_store jsonb := shop.edits_note_input(body, true);
    note public.user_preference;
BEGIN
    INSERT INTO public.user_preference (id, user_id, key, value)
    VALUES (shop.uid('upref_'), 'shop.notes:' || t, body->>'id', value_to_store)
    ON CONFLICT (user_id, key) WHERE deleted_at IS NULL DO NOTHING
    RETURNING * INTO note;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN jsonb_build_object('note', shop.edits_note_document(note));
END;
$$;

CREATE FUNCTION shop.api_post_notes_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    value_to_store jsonb := shop.edits_note_input(body, false);
    note public.user_preference;
BEGIN
    UPDATE public.user_preference p SET value = value_to_store, updated_at = CURRENT_TIMESTAMP
    WHERE p.user_id = ('shop.notes:' || t) AND p.key = rid AND p.deleted_at IS NULL
    RETURNING p.* INTO note;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('note', shop.edits_note_document(note));
END;
$$;

CREATE FUNCTION shop.api_delete_notes_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    DELETE FROM public.user_preference p
    WHERE p.user_id = ('shop.notes:' || t) AND p.key = rid AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('note', jsonb_build_object('id', rid, 'deleted', true));
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.api_get_notes(text, text, text, text, text, jsonb),
    shop.api_get_notes_one(text, text, text, text, text, jsonb),
    shop.api_post_notes(text, text, text, text, text, jsonb),
    shop.api_post_notes_one(text, text, text, text, text, jsonb),
    shop.api_delete_notes_one(text, text, text, text, text, jsonb) FROM PUBLIC;

COMMIT;
