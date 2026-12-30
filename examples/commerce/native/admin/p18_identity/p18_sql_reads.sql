-- p18 identity read extensions: free-text search for publishable API keys.
-- Medusa 2.25.6 integration-tests/http/__tests__/api-key/admin/api-key.spec.ts line 82
-- and publishable-key.spec.ts line 72 both exercise GET /admin/api-keys?q=<term>.
-- The base shop.api_keyadmin_list rejects any non-empty body, so this adds a
-- separate entry point that accepts q and performs case-insensitive substring
-- matching on the title column.

CREATE FUNCTION shop.p18_keyadmin_search_term(term text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT octet_length(term) BETWEEN 1 AND 64 AND term ~ '[^[:space:]]'
        AND term !~ '[[:cntrl:]]';
$$;

-- List publishable API keys with optional free-text search on title.
-- Response shape matches Medusa: { api_keys: [...], count, limit, offset }
-- Each key card uses shop.keyadmin_document for consistency.
-- Uses SQL-level LIMIT/OFFSET for efficient pagination instead of fetching all rows.
CREATE FUNCTION shop.p18_api_keyadmin_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE tenant_prefix text := shop.keyadmin_prefix(t);
DECLARE term text := body->>'q';
DECLARE width_text text := coalesce(body->>'limit', '20');
DECLARE start_text text := coalesce(body->>'offset', '0');
DECLARE width integer;
DECLARE start_at integer;
DECLARE result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR width_text !~ '^[0-9]{1,7}$' OR start_text !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    width := width_text::integer;
    start_at := start_text::integer;
    IF width > 100 OR start_at > 1000000 THEN PERFORM shop.reject(400); END IF;

    -- Validate allowed query parameters: q, limit, offset
    IF EXISTS (
        SELECT FROM jsonb_each(body) e
        WHERE e.key NOT IN ('q', 'limit', 'offset')
    ) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate q if present
    IF body ? 'q' THEN
        IF jsonb_typeof(body->'q') <> 'string' OR NOT shop.p18_keyadmin_search_term(term) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    SELECT jsonb_build_object('api_keys', coalesce(jsonb_agg(shop.keyadmin_document(t, k)
        ORDER BY k.created_at DESC, k.id DESC), '[]'::jsonb), 'count', count(*),
        'limit', width, 'offset', start_at) INTO result
    FROM (
        SELECT k.* FROM public.api_key k
        WHERE starts_with(k.id, tenant_prefix) AND char_length(k.id) = char_length(tenant_prefix) + 35
            AND right(k.id, 35) COLLATE "C" ~ '^pk_[0-9a-f]{32}$'
            AND k.type = 'publishable' AND k.deleted_at IS NULL
            AND (term IS NULL OR strpos(lower(k.title), lower(term)) > 0)
        ORDER BY k.created_at DESC, k.id DESC
        LIMIT width OFFSET start_at
    ) k;

    RETURN result;
END $$;

REVOKE EXECUTE ON FUNCTION shop.p18_api_keyadmin_list(text,text,text,text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shop.p18_api_keyadmin_list(text,text,text,text,text,jsonb) TO shop;
