-- p02 auth SQL reads: list and detail projections for auth identities,
-- provider identities, MFA factors, recovery codes, and verification state.
-- All functions are prefixed with p02_ and live in the shop schema.
-- They read from the Medusa public schema tables without modifying them.

-- ============================================================================
-- Provider discovery helpers
-- ============================================================================

-- Medusa auth providers are registered in the application module, not stored
-- in the database. This function returns a static list of known providers
-- with their metadata, matching Medusa's GET /auth/:actor_type/providers shape.
-- In a full implementation, this would query a config table or module registry.
CREATE FUNCTION shop.p02_list_auth_providers(
    allowed_ids text[] DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    all_providers jsonb := '[
        {"id": "emailpass", "identifier": "emailpass", "display_name": "Email/Password Authentication", "flow": "credentials"},
        {"id": "google", "identifier": "google", "display_name": "Google", "flow": "redirect"},
        {"id": "facebook", "identifier": "facebook", "display_name": "Facebook", "flow": "redirect"},
        {"id": "github", "identifier": "github", "display_name": "GitHub", "flow": "redirect"},
        {"id": "apple", "identifier": "apple", "display_name": "Apple", "flow": "redirect"},
        {"id": "linkedin", "identifier": "linkedin", "display_name": "LinkedIn", "flow": "redirect"},
        {"id": "twitter", "identifier": "twitter", "display_name": "Twitter", "flow": "redirect"},
        {"id": "microsoft", "identifier": "microsoft", "display_name": "Microsoft", "flow": "redirect"},
        {"id": "saml", "identifier": "saml", "display_name": "SAML", "flow": "redirect"},
        {"id": "openid", "identifier": "openid", "display_name": "OpenID Connect", "flow": "redirect"}
    ]'::jsonb;
    filtered jsonb;
BEGIN
    IF allowed_ids IS NULL OR array_length(allowed_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('providers', all_providers);
    END IF;

    -- Filter providers by allowed_ids
    SELECT jsonb_agg(p) INTO filtered
    FROM jsonb_array_elements(all_providers) AS p
    WHERE (p->>'id') = ANY(allowed_ids);

    RETURN jsonb_build_object(
        'providers',
        COALESCE(filtered, '[]'::jsonb)
    );
END $$;

-- Derive the set of distinct providers actually used in the system
-- by examining provider_identity rows. Returns unique provider names.
CREATE FUNCTION shop.p02_list_active_providers(
    t text DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'active_providers',
        COALESCE(
            jsonb_agg(DISTINCT pi.provider ORDER BY pi.provider),
            '[]'::jsonb
        )
    )
    FROM public.provider_identity pi
    WHERE pi.deleted_at IS NULL
      AND (t IS NULL OR pi.entity_id LIKE t || '_%');
$$;

-- ============================================================================
-- Auth identity projections
-- ============================================================================

-- Build an auth identity document for API responses.
-- Excludes sensitive fields; includes app_metadata and linked provider count.
CREATE FUNCTION shop.p02_auth_identity_document(
    t text,
    ai public.auth_identity
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', ai.id,
        'app_metadata', COALESCE(ai.app_metadata, '{}'::jsonb),
        'created_at', ai.created_at,
        'updated_at', ai.updated_at,
        'provider_count', (
            SELECT COUNT(*)
            FROM public.provider_identity pi
            WHERE pi.auth_identity_id = ai.id
              AND pi.deleted_at IS NULL
        )
    );
$$;

-- Retrieve a single auth identity by ID, scoped to tenant via provider_identity linkage.
-- Returns NULL if not found or soft-deleted.
CREATE FUNCTION shop.p02_get_auth_identity(
    t text,
    auth_identity_id text
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.p02_auth_identity_document(t, ai)
    FROM public.auth_identity ai
    WHERE ai.id = auth_identity_id
      AND ai.deleted_at IS NULL
      AND EXISTS (
          SELECT 1 FROM public.provider_identity pi
          WHERE pi.auth_identity_id = ai.id
            AND pi.deleted_at IS NULL
            AND pi.entity_id LIKE t || '_%'
      )
    LIMIT 1;
$$;

-- ============================================================================
-- Provider identity projections
-- ============================================================================

-- Build a provider identity document for API responses.
-- Includes provider name, entity_id, and user_metadata.
CREATE FUNCTION shop.p02_provider_identity_document(
    t text,
    pi public.provider_identity
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', pi.id,
        'entity_id', pi.entity_id,
        'provider', pi.provider,
        'auth_identity_id', pi.auth_identity_id,
        'user_metadata', COALESCE(pi.user_metadata, '{}'::jsonb),
        'provider_metadata', COALESCE(pi.provider_metadata, '{}'::jsonb),
        'created_at', pi.created_at,
        'updated_at', pi.updated_at
    );
$$;

-- List provider identities linked to a specific auth identity.
-- Used by GET /auth/:auth_provider/user and admin provider-link management.
CREATE FUNCTION shop.p02_list_provider_identities(
    t text,
    auth_identity_id text
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'provider_identities',
        COALESCE(
            jsonb_agg(
                shop.p02_provider_identity_document(t, pi)
                ORDER BY pi.provider COLLATE "C", pi.created_at DESC
            ),
            '[]'::jsonb
        ),
        'count', COUNT(*)
    )
    FROM public.provider_identity pi
    WHERE pi.auth_identity_id = auth_identity_id
      AND pi.deleted_at IS NULL;
$$;

-- Find a provider identity by entity_id (e.g., email) and provider name.
-- Used during login and user provisioning flows.
CREATE FUNCTION shop.p02_find_provider_identity(
    t text,
    provider_name text,
    entity_id text
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.p02_provider_identity_document(t, pi)
    FROM public.provider_identity pi
    WHERE pi.provider = provider_name
      AND pi.entity_id = entity_id
      AND pi.deleted_at IS NULL
    LIMIT 1;
$$;

-- ============================================================================
-- MFA factor projections
-- ============================================================================

-- Build an MFA factor document for API responses.
-- Matches Medusa's mfa_factor shape: { id, provider, status, ... }
CREATE FUNCTION shop.p02_mfa_factor_document(
    f public.auth_mfa_factor
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', f.id,
        'auth_identity_id', f.auth_identity_id,
        'provider', f.provider,
        'status', f.status,
        'provider_metadata', COALESCE(f.provider_metadata, '{}'::jsonb),
        'metadata', COALESCE(f.metadata, '{}'::jsonb),
        'created_at', f.created_at,
        'updated_at', f.updated_at
    );
$$;

-- List MFA factors for an auth identity.
-- Matches Medusa's GET /auth/mfa/factors response: { mfa_factors: [...] }
CREATE FUNCTION shop.p02_list_mfa_factors(
    auth_identity_id text,
    status_filter text DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'mfa_factors',
        COALESCE(
            jsonb_agg(
                shop.p02_mfa_factor_document(f)
                ORDER BY f.created_at DESC
            ),
            '[]'::jsonb
        )
    )
    FROM public.auth_mfa_factor f
    WHERE f.auth_identity_id = auth_identity_id
      AND f.deleted_at IS NULL
      AND (status_filter IS NULL OR f.status = status_filter);
$$;

-- Check if an auth identity has any enabled MFA factors.
-- Used for JWT claim generation (mfa_enabled flag).
CREATE FUNCTION shop.p02_has_enabled_mfa(
    auth_identity_id text
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.auth_mfa_factor f
        WHERE f.auth_identity_id = auth_identity_id
          AND f.status = 'enabled'
          AND f.deleted_at IS NULL
    );
$$;

-- Count enabled MFA factors for an auth identity.
CREATE FUNCTION shop.p02_count_enabled_mfa_factors(
    auth_identity_id text
) RETURNS integer
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT COUNT(*)::integer
    FROM public.auth_mfa_factor f
    WHERE f.auth_identity_id = auth_identity_id
      AND f.status = 'enabled'
      AND f.deleted_at IS NULL;
$$;

-- ============================================================================
-- MFA recovery code projections
-- ============================================================================

-- List recovery code metadata for an auth identity.
-- Does NOT return the actual codes (they are hashed).
-- Returns count and creation timestamps.
CREATE FUNCTION shop.p02_list_recovery_codes_meta(
    auth_identity_id text
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'recovery_codes_count', COUNT(*),
        'oldest_created_at', MIN(rc.created_at),
        'newest_created_at', MAX(rc.created_at)
    )
    FROM public.auth_mfa_recovery_code rc
    WHERE rc.auth_identity_id = auth_identity_id
      AND rc.deleted_at IS NULL;
$$;

-- ============================================================================
-- Password reset token projections
-- ============================================================================

-- Check if a valid (non-expired, non-deleted) reset token exists for an auth identity.
-- Does NOT return the token hash.
CREATE FUNCTION shop.p02_has_active_reset_token(
    auth_identity_id text
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.auth_password_reset_token rt
        WHERE rt.auth_identity_id = auth_identity_id
          AND rt.expires_at > NOW()
          AND rt.deleted_at IS NULL
    );
$$;

-- Get the most recent reset token metadata for an auth identity.
-- Returns { expires_at, created_at } but NOT the token_hash.
CREATE FUNCTION shop.p02_latest_reset_token_meta(
    auth_identity_id text
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'expires_at', rt.expires_at,
        'created_at', rt.created_at,
        'entity_id', rt.entity_id,
        'provider_identity_id', rt.provider_identity_id
    )
    FROM public.auth_password_reset_token rt
    WHERE rt.auth_identity_id = auth_identity_id
      AND rt.deleted_at IS NULL
    ORDER BY rt.created_at DESC
    LIMIT 1;
$$;

-- ============================================================================
-- Email verification projections
-- ============================================================================

-- Get verification status for an auth identity.
-- Returns { verified_at, requested_at, entity_type, code_provider } or null.
CREATE FUNCTION shop.p02_get_verification_status(
    auth_identity_id text,
    entity_type text DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', v.id,
        'auth_identity_id', v.auth_identity_id,
        'entity_id', v.entity_id,
        'entity_type', v.entity_type,
        'code_provider', v.code_provider,
        'verified_at', v.verified_at,
        'requested_at', v.requested_at,
        'provider_metadata', COALESCE(v.provider_metadata, '{}'::jsonb),
        'metadata', COALESCE(v.metadata, '{}'::jsonb)
    )
    FROM public.auth_verification v
    WHERE v.auth_identity_id = auth_identity_id
      AND v.deleted_at IS NULL
      AND (entity_type IS NULL OR v.entity_type = entity_type)
    ORDER BY v.requested_at DESC
    LIMIT 1;
$$;

-- Check if an auth identity has a pending (unverified) verification request.
CREATE FUNCTION shop.p02_has_pending_verification(
    auth_identity_id text,
    entity_type text DEFAULT NULL
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.auth_verification v
        WHERE v.auth_identity_id = auth_identity_id
          AND v.verified_at IS NULL
          AND v.deleted_at IS NULL
          AND (entity_type IS NULL OR v.entity_type = entity_type)
    );
$$;

-- ============================================================================
-- Auth context assembly (for session/token refresh)
-- ============================================================================

-- Assemble the full auth context for a given auth identity and provider.
-- This matches the structure returned by POST /auth/session and used in JWT claims.
-- Returns { auth_identity_id, actor_id, actor_type, auth_provider, app_metadata,
--           user_metadata, mfa_enabled, mfa_challenge_completed_at }
CREATE FUNCTION shop.p02_assemble_auth_context(
    auth_identity_id text,
    auth_provider text,
    actor_type text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    ai public.auth_identity;
    pi public.provider_identity;
    entity_id_key text := actor_type || '_id';
    actor_id_val text;
    mfa_enabled_val boolean;
BEGIN
    -- Fetch auth identity
    SELECT * INTO ai FROM public.auth_identity
    WHERE id = auth_identity_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    -- Fetch provider identity
    SELECT * INTO pi FROM public.provider_identity
    WHERE auth_identity_id = auth_identity_id
      AND provider = auth_provider
      AND deleted_at IS NULL
    LIMIT 1;

    -- Extract actor_id from app_metadata
    actor_id_val := COALESCE(ai.app_metadata->>entity_id_key, '');

    -- Check MFA status
    mfa_enabled_val := shop.p02_has_enabled_mfa(auth_identity_id);

    RETURN jsonb_build_object(
        'auth_identity_id', auth_identity_id,
        'actor_id', actor_id_val,
        'actor_type', actor_type,
        'auth_provider', auth_provider,
        'app_metadata', COALESCE(ai.app_metadata, '{}'::jsonb),
        'user_metadata', COALESCE(pi.user_metadata, '{}'::jsonb),
        'mfa_enabled', mfa_enabled_val,
        'mfa_challenge_completed_at', NULL
    );
END $$;

-- ============================================================================
-- Access control
-- ============================================================================

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
