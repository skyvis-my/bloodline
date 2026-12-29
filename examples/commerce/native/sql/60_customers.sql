CREATE FUNCTION shop.customer_get(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('customer', jsonb_build_object(
        'id', c.id, 'email', c.email, 'company_name', c.company_name,
        'first_name', c.first_name, 'last_name', c.last_name, 'phone', c.phone,
        'metadata', COALESCE(c.metadata->'profile', '{}'::jsonb), 'has_account', c.has_account,
        'created_at', extract(epoch FROM c.created_at)::bigint,
        'updated_at', extract(epoch FROM c.updated_at)::bigint,
        'addresses', COALESCE((
            SELECT jsonb_agg(shop.address_document(a) ORDER BY a.created_at, a.id)
            FROM public.customer_address a
            WHERE a.customer_id = c.id AND a.deleted_at IS NULL
        ), '[]'::jsonb))) INTO result
    FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.has_account AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END $$;

CREATE FUNCTION shop.customer_profile_patch(body jsonb, creating boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    profile jsonb := COALESCE(body->'metadata', '{}'::jsonb);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR body - ARRAY['email', 'company_name', 'first_name', 'last_name', 'phone', 'metadata'] <> '{}'::jsonb
       OR jsonb_typeof(profile) <> 'object'
       OR creating <> (body ? 'email') THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_each(body - 'metadata')
        WHERE jsonb_typeof(value) <> 'string'
           OR octet_length(value#>>'{}') > CASE key WHEN 'email' THEN 254 WHEN 'phone' THEN 32 ELSE 128 END
           OR (value <> '""'::jsonb AND (value#>>'{}') !~ '[^[:space:]]')
    ) OR (creating AND body->>'email' !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN profile;
END $$;

CREATE FUNCTION shop.customer_update(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    patch jsonb := shop.customer_profile_patch(body, false);
    removed text[] := ARRAY(SELECT key FROM jsonb_each(patch) WHERE value = '""'::jsonb);
BEGIN
    UPDATE public.customer c SET
        company_name = NULLIF(COALESCE(body->>'company_name', c.company_name), ''),
        first_name = NULLIF(COALESCE(body->>'first_name', c.first_name), ''),
        last_name = NULLIF(COALESCE(body->>'last_name', c.last_name), ''),
        phone = NULLIF(COALESCE(body->>'phone', c.phone), ''),
        metadata = c.metadata || jsonb_build_object('profile',
            (COALESCE(c.metadata->'profile', '{}'::jsonb) || patch) - removed),
        updated_at = CURRENT_TIMESTAMP
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.has_account AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.customer_get(t, who, rid, body);
END $$;

CREATE FUNCTION shop.customer_register(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    patch jsonb := shop.customer_profile_patch(body, true);
    removed text[] := ARRAY(SELECT key FROM jsonb_each(patch) WHERE value = '""'::jsonb);
BEGIN
    IF NULLIF(t, '') IS NULL OR NULLIF(who, '') IS NULL THEN PERFORM shop.reject(400); END IF;

    -- Serialize registrations for the same tenant and authenticated subject.
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.customer', t, who)::text, 0));
    IF EXISTS (
        SELECT FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
          AND c.has_account AND c.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.customer (id, email, company_name, first_name, last_name, phone, has_account, metadata)
    VALUES (shop.uid('cus_'), body->>'email', NULLIF(body->>'company_name', ''),
            NULLIF(body->>'first_name', ''), NULLIF(body->>'last_name', ''),
            NULLIF(body->>'phone', ''), true,
            jsonb_build_object('tenant', t, 'subject', who, 'profile', patch - removed))
    ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN shop.customer_get(t, who, rid, body);
END $$;

INSERT INTO public.customer (id, email, first_name, has_account, metadata)
VALUES
    ('cus_alice', 'alice@example.test', 'Alice', true, '{"tenant":"demo","subject":"alice"}'),
    ('cus_bob', 'bob@example.test', 'Bob', true, '{"tenant":"demo","subject":"bob"}'),
    ('cus_other', 'other@example.test', 'Other', true, '{"tenant":"second","subject":"other"}');
