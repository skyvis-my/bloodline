-- Read the dispatcher’s transaction-local request context. An omitted If-Match
-- is distinct from a stale revision, and an empty JSON object is still a body.
CREATE FUNCTION shop.edits_expected() RETURNS bigint
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(nullif(current_setting('shop.expected', true), '')::bigint, 0)
$$;

CREATE FUNCTION shop.edits_body_present() RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(nullif(current_setting('shop.has_body', true), '')::boolean, false)
$$;
