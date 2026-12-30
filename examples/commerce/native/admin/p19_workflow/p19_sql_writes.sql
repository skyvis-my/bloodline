-- P19 lane: Cloud announcement preferences and announcement proxy stub.
-- These functions implement the write paths for cloud preference persistence
-- and graceful announcement fallback when the cloud API is unreachable.
-- All identifiers prefixed with p19_ to avoid collision with other lanes.

-- Preference storage uses a simple key-value table scoped to tenant organization.
-- Categories are constrained to the known set: security, feature, cloud.
CREATE TABLE IF NOT EXISTS public.p19_cloud_preferences (
    id text PRIMARY KEY,
    tenant text NOT NULL,
    category text NOT NULL CHECK (category IN ('security', 'feature', 'cloud')),
    enabled boolean NOT NULL DEFAULT true,
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant, category)
);

GRANT SELECT, INSERT, UPDATE ON public.p19_cloud_preferences TO shop;

-- Validate preference category against known values.
CREATE FUNCTION shop.p19_valid_preference_category(category text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT category IN ('security', 'feature', 'cloud')
$$;

-- Get all preferences for a tenant, defaulting to enabled=true if no rows exist.
CREATE FUNCTION shop.p19_cloud_preferences_get(t text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'announcement_preferences',
        jsonb_build_object(
            'security', coalesce(bool_or(CASE WHEN category = 'security' THEN enabled END), true),
            'feature', coalesce(bool_or(CASE WHEN category = 'feature' THEN enabled END), true),
            'cloud', coalesce(bool_or(CASE WHEN category = 'cloud' THEN enabled END), true)
        )
    ) INTO result
    FROM public.p19_cloud_preferences
    WHERE tenant = t;

    -- If no preferences exist yet, return defaults (all enabled).
    IF result IS NULL THEN
        result := jsonb_build_object('announcement_preferences',
            jsonb_build_object('security', true, 'feature', true, 'cloud', true));
    END IF;

    RETURN result;
END $$;

-- Update one or more preference categories for a tenant.
-- Only known categories are accepted; unknown categories are rejected with 400.
-- Returns the full preference set after update.
CREATE FUNCTION shop.p19_cloud_preferences_update(t text, who text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path = pg_catalog AS $$
DECLARE
    cat text;
    val boolean;
    pref_key text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate each key in the body is a known category.
    FOR cat IN SELECT key FROM jsonb_each_text(body) LOOP
        IF NOT shop.p19_valid_preference_category(cat) OR jsonb_typeof(body->cat) IS DISTINCT FROM 'boolean' THEN
            PERFORM shop.reject(400);
        END IF;
        val := (body->>cat)::boolean;
        pref_key := t || ':' || cat;

        INSERT INTO public.p19_cloud_preferences (id, tenant, category, enabled, updated_at)
        VALUES (pref_key, t, cat, val, now())
        ON CONFLICT (tenant, category) DO UPDATE
        SET enabled = excluded.enabled, updated_at = now()
        WHERE public.p19_cloud_preferences.tenant = t;
    END LOOP;

    RETURN shop.p19_cloud_preferences_get(t);
END $$;

-- Cloud announcements proxy stub.
-- In production this would call the Medusa Cloud API with x-medusa-organization header.
-- For the native example, it returns an empty list gracefully, matching the error-handling
-- behavior when the cloud API is unreachable or returns an error.
-- When preferences disable all categories, no upstream call is made (returns empty immediately).
CREATE FUNCTION shop.p19_cloud_announcements_list(t text, who text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    prefs jsonb;
    any_enabled boolean := false;
BEGIN
    -- Check if any categories are enabled.
    prefs := shop.p19_cloud_preferences_get(t)->'announcement_preferences';
    IF (prefs->>'security')::boolean OR (prefs->>'feature')::boolean OR (prefs->>'cloud')::boolean THEN
        any_enabled := true;
    END IF;

    -- If all categories disabled, return empty without attempting upstream call.
    IF NOT any_enabled THEN
        RETURN jsonb_build_object('announcements', '[]'::jsonb);
    END IF;

    -- Native example has no cloud API integration. Return empty list gracefully,
    -- matching the behavior when cloud API responds with error or is unreachable.
    RETURN jsonb_build_object('announcements', '[]'::jsonb);
END $$;

-- Cloud auth user creation/linking stub.
-- In production this would check JWT auth_context for actor_id, email, provider="cloud".
-- For the native example, this rejects with 401 since there is no cloud identity provider.
CREATE FUNCTION shop.p19_cloud_auth_user_create(t text, who text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    -- Native example manages login directly; no cloud identity provider callback.
    -- Reject with 401 to match expected behavior for non-cloud identities.
    PERFORM shop.reject(401);
    RETURN '{}'::jsonb;  -- Unreachable, but satisfies return type.
END $$;
