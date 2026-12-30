-- p02 auth policy SQL functions for role/permission checks, publishable-key
-- scoping, and credential-update tracking. All names prefixed with p02_ to
-- avoid collisions with other lanes and existing shop.* functions.

-- ─── Actor-type isolation helpers ────────────────────────────────────────────

-- Validate that an auth identity can authenticate for the requested actor type.
-- Returns the physical actor ID when the identity is linked to that actor type,
-- or NULL when the identity exists but is not associated with the requested
-- actor type (actorless). Raises 401 when the identity does not exist or is
-- deleted.
CREATE FUNCTION shop.p02_check_actor_type(
    t text,
    auth_identity_id text,
    actor_type text
) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    app_meta jsonb;
    actor_key text;
BEGIN
    IF actor_type NOT IN ('user', 'customer') THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT a.app_metadata INTO app_meta
    FROM public.auth_identity a
    WHERE a.id = auth_identity_id AND a.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(401);
    END IF;

    -- Tenant must match
    IF app_meta->>'tenant' <> t THEN
        PERFORM shop.reject(401);
    END IF;

    actor_key := app_meta->>(actor_type || '_id');

    -- If actor_key is present, return it (linked actor).
    -- If absent, return empty string (actorless, e.g., during registration).
    RETURN COALESCE(actor_key, '');
END $$;

-- Enforce actor-type isolation: reject if the identity is linked to a different
-- actor type than requested. This implements Medusa's requireActorAssociation
-- behavior where a customer identity cannot log in as a user and vice versa.
CREATE FUNCTION shop.p02_enforce_actor_isolation(
    t text,
    auth_identity_id text,
    actor_type text
) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    app_meta jsonb;
    requested_key text;
    other_key text;
BEGIN
    IF actor_type NOT IN ('user', 'customer') THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT a.app_metadata INTO app_meta
    FROM public.auth_identity a
    WHERE a.id = auth_identity_id AND a.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(401);
    END IF;

    IF app_meta->>'tenant' <> t THEN
        PERFORM shop.reject(401);
    END IF;

    requested_key := app_meta->>(actor_type || '_id');
    other_key := CASE WHEN actor_type = 'user' THEN app_meta->>'customer_id'
                      ELSE app_meta->>'user_id' END;

    -- If the identity is linked to the OTHER actor type, reject.
    -- If linked to the requested type or neither, allow.
    IF other_key IS NOT NULL AND requested_key IS NULL THEN
        PERFORM shop.reject(401);
    END IF;
END $$;

-- ─── Publishable key validation ──────────────────────────────────────────────

-- Validate a publishable API key exists, is not revoked, and belongs to the
-- given tenant. Returns the key record. Used by storefront routes to scope
-- access to specific sales channels.
CREATE FUNCTION shop.p02_validate_publishable_key(
    t text,
    key_id text
) RETURNS public.api_key
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    k public.api_key;
BEGIN
    -- Key IDs are prefixed with tenant + pk_ + 32 hex chars
    IF key_id IS NULL OR length(key_id) < 37 THEN
        PERFORM shop.reject(401);
    END IF;

    SELECT * INTO k FROM public.api_key
    WHERE id = key_id
      AND type = 'publishable'
      AND deleted_at IS NULL
      AND (revoked_at IS NULL OR revoked_at > CURRENT_TIMESTAMP);

    IF NOT FOUND THEN
        PERFORM shop.reject(401);
    END IF;

    -- Verify tenant ownership via the key ID prefix pattern
    -- Keys created by shop.keyadmin_create use tenant-prefixed IDs
    IF NOT starts_with(k.id, shop.keyadmin_prefix(t)) THEN
        PERFORM shop.reject(401);
    END IF;

    RETURN k;
END $$;

-- Get the sales channels associated with a publishable key for the given tenant.
-- Returns an array of channel IDs. Empty array means the key has no channel
-- restrictions (can access all tenant channels).
CREATE FUNCTION shop.p02_key_sales_channels(
    t text,
    key_id text
) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        ARRAY_AGG(c.external_id ORDER BY c.external_id),
        ARRAY[]::text[]
    )
    FROM public.publishable_api_key_sales_channel binding
    JOIN public.sales_channel c ON c.id = binding.sales_channel_id
    WHERE binding.publishable_key_id = key_id
      AND binding.deleted_at IS NULL
      AND c.deleted_at IS NULL
      AND c.metadata->>'tenant' = t
$$;

-- Check if a sales channel is accessible through the given publishable key.
-- Returns true if the key has no channel restrictions or if the channel is
-- explicitly linked to the key.
CREATE FUNCTION shop.p02_key_allows_channel(
    t text,
    key_id text,
    channel_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    channels text[];
BEGIN
    channels := shop.p02_key_sales_channels(t, key_id);

    -- No channel restrictions means all channels are accessible
    IF cardinality(channels) = 0 THEN
        RETURN true;
    END IF;

    RETURN channel_id = ANY(channels);
END $$;

-- ─── Credential update tracking ──────────────────────────────────────────────

-- Record that credentials were updated for an auth identity. This is used to
-- invalidate tokens issued before the update (Medusa's validateTokenIssuedAfterCredentialsUpdate).
-- Stores the update timestamp in auth_identity.app_metadata.
CREATE FUNCTION shop.p02_record_credentials_updated(
    auth_identity_id text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.auth_identity
    SET app_metadata = jsonb_set(
            COALESCE(app_metadata, '{}'::jsonb),
            '{credentials_updated_at}',
            to_jsonb(CURRENT_TIMESTAMP)
        ),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = auth_identity_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
END $$;

-- Check if a token was issued after the last credentials update.
-- Returns true if the token's iat (issued at) is >= credentials_updated_at,
-- or if no credentials update has been recorded.
CREATE FUNCTION shop.p02_token_issued_after_credentials_update(
    auth_identity_id text,
    token_iat timestamptz
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    app_meta jsonb;
    creds_updated timestamptz;
BEGIN
    SELECT a.app_metadata INTO app_meta
    FROM public.auth_identity a
    WHERE a.id = auth_identity_id AND a.deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    creds_updated := (app_meta->>'credentials_updated_at')::timestamptz;

    -- If no credentials update recorded, any token is valid
    IF creds_updated IS NULL THEN
        RETURN true;
    END IF;

    RETURN token_iat >= creds_updated;
END $$;

-- ─── MFA state helpers ───────────────────────────────────────────────────────

-- Check if an auth identity has any enabled MFA factors.
CREATE FUNCTION shop.p02_mfa_enabled(
    auth_identity_id text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.auth_mfa_factor f
        WHERE f.auth_identity_id = auth_identity_id
          AND f.status = 'enabled'
          AND f.deleted_at IS NULL
    )
$$;

-- Get the count of enabled MFA factors for an auth identity.
CREATE FUNCTION shop.p02_mfa_factor_count(
    auth_identity_id text
) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT count(*) FROM public.auth_mfa_factor f
    WHERE f.auth_identity_id = auth_identity_id
      AND f.status = 'enabled'
      AND f.deleted_at IS NULL
$$;

-- Validate that an MFA challenge belongs to the given auth identity and is
-- not yet completed. Returns the challenge record.
CREATE FUNCTION shop.p02_validate_mfa_challenge(
    auth_identity_id text,
    challenge_id text
) RETURNS public.auth_mfa_challenge
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    challenge public.auth_mfa_challenge;
BEGIN
    SELECT * INTO challenge FROM public.auth_mfa_challenge
    WHERE id = challenge_id
      AND auth_identity_id = auth_identity_id
      AND completed_at IS NULL
      AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN challenge;
END $$;

-- Mark an MFA challenge as completed. Returns the completion timestamp.
CREATE FUNCTION shop.p02_complete_mfa_challenge(
    challenge_id text
) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    now_ts timestamptz;
BEGIN
    now_ts := CURRENT_TIMESTAMP;

    UPDATE public.auth_mfa_challenge
    SET completed_at = now_ts, updated_at = now_ts
    WHERE id = challenge_id
      AND completed_at IS NULL
      AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN now_ts;
END $$;

-- Increment the attempt counter for an MFA challenge. Returns the new count.
CREATE FUNCTION shop.p02_increment_mfa_attempts(
    challenge_id text
) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    attempts integer;
BEGIN
    UPDATE public.auth_mfa_challenge
    SET attempts = attempts + 1, updated_at = CURRENT_TIMESTAMP
    WHERE id = challenge_id AND deleted_at IS NULL
    RETURNING attempts INTO attempts;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN attempts;
END $$;

-- ─── Recovery code helpers ───────────────────────────────────────────────────

-- Generate recovery codes for an auth identity. Deletes any existing unused
-- codes and inserts new ones. Returns an array of plaintext codes (only
-- returned once, never stored in plaintext).
CREATE FUNCTION shop.p02_generate_recovery_codes(
    auth_identity_id text,
    code_count integer DEFAULT 10
) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    codes text[];
    code text;
    code_hash text;
    code_id text;
BEGIN
    IF code_count < 1 OR code_count > 20 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Delete existing unused recovery codes
    DELETE FROM public.auth_mfa_recovery_code
    WHERE auth_identity_id = auth_identity_id
      AND used_at IS NULL
      AND deleted_at IS NULL;

    codes := ARRAY[]::text[];

    FOR i IN 1..code_count LOOP
        code := encode(gen_random_bytes(16), 'hex');
        code_hash := encode(sha256(convert_to(code, 'UTF8')), 'hex');
        code_id := shop.uid('rc_');

        INSERT INTO public.auth_mfa_recovery_code
            (id, auth_identity_id, code_hash, created_at)
        VALUES (code_id, auth_identity_id, code_hash, CURRENT_TIMESTAMP);

        codes := array_append(codes, code);
    END LOOP;

    RETURN codes;
END $$;

-- Validate and consume a recovery code. Returns true if the code was valid
-- and marked as used. Returns false if the code was invalid or already used.
CREATE FUNCTION shop.p02_consume_recovery_code(
    auth_identity_id text,
    code text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    code_hash text;
    matched boolean;
BEGIN
    code_hash := encode(sha256(convert_to(code, 'UTF8')), 'hex');

    UPDATE public.auth_mfa_recovery_code
    SET used_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE auth_identity_id = auth_identity_id
      AND code_hash = code_hash
      AND used_at IS NULL
      AND deleted_at IS NULL;

    GET DIAGNOSTICS matched = ROW_COUNT;

    RETURN matched > 0;
END $$;

-- ─── Email verification helpers ──────────────────────────────────────────────

-- Check if an auth identity's email has been verified.
CREATE FUNCTION shop.p02_email_verified(
    auth_identity_id text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.auth_verification v
        WHERE v.auth_identity_id = auth_identity_id
          AND v.verified_at IS NOT NULL
          AND v.deleted_at IS NULL
    )
$$;

-- Record email verification for an auth identity.
CREATE FUNCTION shop.p02_record_email_verified(
    auth_identity_id text
) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    now_ts timestamptz;
BEGIN
    now_ts := CURRENT_TIMESTAMP;

    -- Update existing unverified record or insert new one
    INSERT INTO public.auth_verification
        (id, auth_identity_id, verified_at, created_at)
    VALUES (
        shop.uid('verif_'),
        auth_identity_id,
        now_ts,
        now_ts
    )
    ON CONFLICT (auth_identity_id) DO UPDATE
    SET verified_at = EXCLUDED.verified_at,
        updated_at = now_ts
    WHERE auth_verification.verified_at IS NULL
    RETURNING verified_at INTO now_ts;

    IF NOT FOUND THEN
        -- Already verified, return existing timestamp
        SELECT v.verified_at INTO now_ts
        FROM public.auth_verification v
        WHERE v.auth_identity_id = auth_identity_id
          AND v.verified_at IS NOT NULL
        LIMIT 1;
    END IF;

    RETURN now_ts;
END $$;

-- ─── Provider allowlist check ────────────────────────────────────────────────

-- Check if a provider is allowed for a given actor type. In Medusa this is
-- configured via projectConfig.http.authMethodsPerActor. Here we use a simple
-- table-based approach: providers not in the denylist are allowed.
-- For now, all providers are allowed for all actor types unless explicitly
-- restricted. This function provides a hook for future configuration.
CREATE FUNCTION shop.p02_provider_allowed_for_actor(
    actor_type text,
    provider text
) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    -- Default: all providers allowed for all actor types
    -- Future: join against a configuration table
    SELECT true
$$;

-- ─── Reset token helpers (extends existing api_staff_reset) ──────────────────

-- Validate a password reset token and return the associated auth identity and
-- provider identity. Marks the token as consumed (deleted) only on successful
-- password update, not on validation.
CREATE FUNCTION shop.p02_validate_reset_token(
    token_secret text
) RETURNS TABLE (
    auth_identity_id text,
    provider_identity_id text,
    entity_id text,
    expires_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    token_hash text;
BEGIN
    token_hash := encode(sha256(convert_to(token_secret, 'UTF8')), 'hex');

    RETURN QUERY
    SELECT r.auth_identity_id, r.provider_identity_id, r.entity_id, r.expires_at
    FROM public.auth_password_reset_token r
    WHERE r.token_hash = token_hash
      AND r.deleted_at IS NULL
      AND r.expires_at > CURRENT_TIMESTAMP;
END $$;

-- Consume (delete) a password reset token after successful password update.
CREATE FUNCTION shop.p02_consume_reset_token(
    token_secret text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    token_hash text;
BEGIN
    token_hash := encode(sha256(convert_to(token_secret, 'UTF8')), 'hex');

    UPDATE public.auth_password_reset_token
    SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE token_hash = token_hash
      AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(401);
    END IF;
END $$;

-- Invalidate all reset tokens for an auth identity (e.g., after password update
-- or when generating a new token).
CREATE FUNCTION shop.p02_invalidate_reset_tokens(
    auth_identity_id text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.auth_password_reset_token
    SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE auth_identity_id = auth_identity_id
      AND deleted_at IS NULL;
END $$;

-- Revoke permissions from PUBLIC for all p02_ functions
REVOKE EXECUTE ON FUNCTION
    shop.p02_check_actor_type(text,text,text),
    shop.p02_enforce_actor_isolation(text,text,text),
    shop.p02_validate_publishable_key(text,text),
    shop.p02_key_sales_channels(text,text),
    shop.p02_key_allows_channel(text,text,text),
    shop.p02_record_credentials_updated(text),
    shop.p02_token_issued_after_credentials_update(text,timestamptz),
    shop.p02_mfa_enabled(text),
    shop.p02_mfa_factor_count(text),
    shop.p02_validate_mfa_challenge(text,text),
    shop.p02_complete_mfa_challenge(text),
    shop.p02_increment_mfa_attempts(text),
    shop.p02_generate_recovery_codes(text,integer),
    shop.p02_consume_recovery_code(text,text),
    shop.p02_email_verified(text),
    shop.p02_record_email_verified(text),
    shop.p02_provider_allowed_for_actor(text,text),
    shop.p02_validate_reset_token(text),
    shop.p02_consume_reset_token(text),
    shop.p02_invalidate_reset_tokens(text)
FROM PUBLIC;

-- Grant to shop role for use by authorized handlers
GRANT EXECUTE ON FUNCTION
    shop.p02_check_actor_type(text,text,text),
    shop.p02_enforce_actor_isolation(text,text,text),
    shop.p02_validate_publishable_key(text,text),
    shop.p02_key_sales_channels(text,text),
    shop.p02_key_allows_channel(text,text,text),
    shop.p02_record_credentials_updated(text),
    shop.p02_token_issued_after_credentials_update(text,timestamptz),
    shop.p02_mfa_enabled(text),
    shop.p02_mfa_factor_count(text),
    shop.p02_validate_mfa_challenge(text,text),
    shop.p02_complete_mfa_challenge(text),
    shop.p02_increment_mfa_attempts(text),
    shop.p02_generate_recovery_codes(text,integer),
    shop.p02_consume_recovery_code(text,text),
    shop.p02_email_verified(text),
    shop.p02_record_email_verified(text),
    shop.p02_provider_allowed_for_actor(text,text),
    shop.p02_validate_reset_token(text),
    shop.p02_consume_reset_token(text),
    shop.p02_invalidate_reset_tokens(text)
TO shop;
