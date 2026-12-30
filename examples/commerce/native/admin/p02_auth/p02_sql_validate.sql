-- p02 Auth validation helpers — Medusa 2.25.6 parity
-- All functions prefixed with p02_ to avoid collision with other lanes.
-- These validation helpers enforce request contracts, error codes, and
-- tenant/actor scoping for auth endpoints. They do not perform mutations;
-- they only validate inputs and return standardized error messages.

-- ============================================================================
-- A. Provider discovery validation
-- ============================================================================

-- Validate actor_type parameter for provider discovery.
-- Medusa supports "user" and "customer" actor types.
CREATE FUNCTION shop.p02_validate_actor_type(actor_type text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF actor_type IS NULL OR actor_type NOT IN ('user', 'customer') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Invalid actor type "%s". Must be "user" or "customer".',
                COALESCE(actor_type, '')));
    END IF;
END $$;

-- Validate that a provider is allowed for the given actor type.
-- In Medusa this comes from projectConfig.http.authMethodsPerActor.
-- For this example we assume emailpass is always allowed for both actor types.
CREATE FUNCTION shop.p02_validate_provider_allowed(actor_type text, auth_provider text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE allowed boolean := false;
BEGIN
    -- In a full implementation this would query a configuration table.
    -- For now we hardcode the allowlist matching Medusa defaults.
    IF auth_provider = 'emailpass' THEN
        allowed := true;
    END IF;

    IF NOT allowed THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Auth provider "%s" is not allowed for actor type "%s".',
                COALESCE(auth_provider, ''), COALESCE(actor_type, '')));
    END IF;
END $$;

-- ============================================================================
-- B. Email and password validation
-- ============================================================================

-- Validate email format for registration and login.
-- Medusa uses standard email validation. We enforce basic RFC 5322 rules.
CREATE FUNCTION shop.p02_validate_email(email text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF email IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Email is required.');
    END IF;

    -- Basic email format check: local@domain.tld
    -- Local part: 1-64 chars, domain: 1-253 chars, total max 254
    IF octet_length(email) > 254
       OR email !~ '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Invalid email format "%s".', left(COALESCE(email, ''), 64)));
    END IF;
END $$;

-- Validate password meets minimum requirements.
-- Medusa default: minimum 8 characters.
CREATE FUNCTION shop.p02_validate_password(password text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF password IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Password is required.');
    END IF;

    IF octet_length(password) < 8 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Password must be at least 8 characters long.');
    END IF;

    -- Medusa does not enforce complexity by default, but we cap length.
    IF octet_length(password) > 72 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Password must not exceed 72 characters.');
    END IF;
END $$;

-- Validate registration body: requires email and password, no extra fields.
CREATE FUNCTION shop.p02_validate_register_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Registration requires email and password.');
    END IF;

    -- Only email and password are accepted at registration.
    IF body - ARRAY['email', 'password'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Registration body must contain only email and password.');
    END IF;

    PERFORM shop.p02_validate_email(body->>'email');
    PERFORM shop.p02_validate_password(body->>'password');
END $$;

-- Validate login body: requires email and password.
CREATE FUNCTION shop.p02_validate_login_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Login requires email and password.');
    END IF;

    -- Login accepts email and password. Extra fields are ignored per Medusa behavior.
    PERFORM shop.p02_validate_email(body->>'email');
    PERFORM shop.p02_validate_password(body->>'password');
END $$;

-- ============================================================================
-- C. Password reset validation
-- ============================================================================

-- Validate reset-password request body: requires identifier.
-- Medusa returns 201 even if the email does not exist (to prevent enumeration).
CREATE FUNCTION shop.p02_validate_reset_password_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb OR body->>'identifier' IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Password reset requires an identifier (email).');
    END IF;

    -- Accept optional metadata field.
    IF body - ARRAY['identifier', 'metadata'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Reset password body must contain only identifier and optional metadata.');
    END IF;

    -- Validate identifier format (should be email for emailpass).
    PERFORM shop.p02_validate_email(body->>'identifier');
END $$;

-- Validate password update body: requires password only.
-- Medusa ignores email field if present.
CREATE FUNCTION shop.p02_validate_update_password_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb OR body->>'password' IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Password update requires a new password.');
    END IF;

    -- Email field is accepted but ignored per Medusa contract.
    PERFORM shop.p02_validate_password(body->>'password');
END $$;

-- ============================================================================
-- D. User provisioning via provider token validation
-- ============================================================================

-- Validate the POST /auth/:provider/user endpoint.
-- This endpoint creates or links a user using a backend-signed JWT.
-- The body should be empty ({}) since all data comes from the token claims.
CREATE FUNCTION shop.p02_validate_user_provisioning_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- Body must be empty; all data comes from the authenticated token.
    IF body IS NULL OR body <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'User provisioning does not accept a request body.');
    END IF;
END $$;

-- ============================================================================
-- E. MFA enrollment validation
-- ============================================================================

-- Validate MFA provider enum. Medusa supports "totp" currently.
CREATE FUNCTION shop.p02_validate_mfa_provider(provider text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF provider IS NULL OR provider <> 'totp' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Invalid MFA provider "%s". Supported: totp.',
                COALESCE(provider, '')));
    END IF;
END $$;

-- Validate MFA factor enrollment body.
CREATE FUNCTION shop.p02_validate_mfa_enrollment_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA enrollment requires provider and label.');
    END IF;

    -- Required: provider, label. Optional: issuer, metadata.
    IF body - ARRAY['provider', 'label', 'issuer', 'metadata'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA enrollment body must contain only provider, label, and optional issuer/metadata.');
    END IF;

    PERFORM shop.p02_validate_mfa_provider(body->>'provider');

    -- Label is required and must be non-empty.
    IF body->>'label' IS NULL OR trim(body->>'label') = '' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA factor label is required.');
    END IF;

    -- Issuer is optional but must be a string if present.
    IF jsonb_typeof(body->'issuer') IS NOT NULL AND jsonb_typeof(body->'issuer') <> 'string' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA issuer must be a string.');
    END IF;

    -- Metadata is optional but must be an object if present.
    IF jsonb_typeof(body->'metadata') IS NOT NULL AND jsonb_typeof(body->'metadata') <> 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA metadata must be an object.');
    END IF;
END $$;

-- Validate MFA verification code (TOTP).
-- TOTP codes are 6 digits.
CREATE FUNCTION shop.p02_validate_totp_code(code text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF code IS NULL OR code !~ '^[0-9]{6}$' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'TOTP code must be a 6-digit number.');
    END IF;
END $$;

-- Validate MFA factor verification body.
CREATE FUNCTION shop.p02_validate_mfa_verify_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb OR body->>'code' IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA verification requires a code.');
    END IF;

    IF body - 'code' <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA verification body must contain only code.');
    END IF;

    PERFORM shop.p02_validate_totp_code(body->>'code');
END $$;

-- ============================================================================
-- F. MFA challenge verification validation
-- ============================================================================

-- Validate MFA challenge verification body.
-- Requires method and code. Method must be "totp" for now.
CREATE FUNCTION shop.p02_validate_mfa_challenge_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA challenge verification requires method and code.');
    END IF;

    IF body - ARRAY['method', 'code'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA challenge verification body must contain only method and code.');
    END IF;

    IF body->>'method' IS NULL OR body->>'method' <> 'totp' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Invalid MFA method "%s". Supported: totp.',
                COALESCE(body->>'method', '')));
    END IF;

    PERFORM shop.p02_validate_totp_code(body->>'code');
END $$;

-- ============================================================================
-- G. MFA recovery codes validation
-- ============================================================================

-- Validate recovery code generation body.
-- Optional: count (default 10, max 20), method and code for regeneration.
CREATE FUNCTION shop.p02_validate_recovery_codes_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE count_val integer;
BEGIN
    IF body IS NULL THEN
        body := '{}'::jsonb;
    END IF;

    -- When regenerating, method and code are required.
    IF body ? 'method' OR body ? 'code' THEN
        IF body->>'method' IS NULL OR body->>'code' IS NULL THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Recovery code regeneration requires both method and code.');
        END IF;

        IF body->>'method' <> 'recovery_code' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                format('Invalid recovery code method "%s". Must be "recovery_code".',
                    COALESCE(body->>'method', '')));
        END IF;

        -- Recovery codes are typically 16 alphanumeric chars.
        IF body->>'code' IS NULL OR octet_length(body->>'code') <> 16
           OR body->>'code' !~ '^[a-zA-Z0-9]{16}$' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Recovery code must be a 16-character alphanumeric string.');
        END IF;
    END IF;

    -- Count is optional, default 10, max 20.
    IF body ? 'count' THEN
        IF jsonb_typeof(body->'count') <> 'number'
           OR (body->>'count') !~ '^[0-9]+$' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Recovery code count must be a number.');
        END IF;

        count_val := (body->>'count')::integer;
        IF count_val < 1 OR count_val > 20 THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Recovery code count must be between 1 and 20.');
        END IF;
    END IF;

    -- No other fields allowed.
    IF body - ARRAY['method', 'code', 'count'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Recovery codes body must contain only method, code, and optional count.');
    END IF;
END $$;

-- ============================================================================
-- H. MFA factor disable validation
-- ============================================================================

-- Validate MFA factor disable body.
-- Optional: method and code for authorization.
CREATE FUNCTION shop.p02_validate_mfa_disable_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL THEN
        body := '{}'::jsonb;
    END IF;

    -- If method is provided, code is also required.
    IF body ? 'method' AND NOT (body ? 'code') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Disabling an MFA factor with method requires a code.');
    END IF;

    IF body ? 'code' AND NOT (body ? 'method') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Disabling an MFA factor with code requires a method.');
    END IF;

    -- No other fields allowed.
    IF body - ARRAY['method', 'code'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'MFA factor disable body must contain only method and code.');
    END IF;
END $$;

-- ============================================================================
-- I. Session management validation
-- ============================================================================

-- Validate session creation body (must be empty).
CREATE FUNCTION shop.p02_validate_session_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Session creation does not accept a request body.');
    END IF;
END $$;

-- ============================================================================
-- J. Token refresh validation
-- ============================================================================

-- Validate token refresh body (must be empty).
CREATE FUNCTION shop.p02_validate_token_refresh_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Token refresh does not accept a request body.');
    END IF;
END $$;

-- ============================================================================
-- K. Email verification validation
-- ============================================================================

-- Validate verification request body.
-- Medusa's verification/request accepts optional metadata.
CREATE FUNCTION shop.p02_validate_verification_request_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL THEN
        body := '{}'::jsonb;
    END IF;

    -- Only metadata is optional.
    IF body - 'metadata' <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Verification request body must contain only optional metadata.');
    END IF;

    -- Metadata must be an object if present.
    IF jsonb_typeof(body->'metadata') IS NOT NULL AND jsonb_typeof(body->'metadata') <> 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Verification metadata must be an object.');
    END IF;
END $$;

-- Validate verification confirmation body.
-- Requires code (the verification token/code).
CREATE FUNCTION shop.p02_validate_verification_confirm_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL OR body = '{}'::jsonb OR body->>'code' IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Verification confirmation requires a code.');
    END IF;

    IF body - 'code' <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Verification confirmation body must contain only code.');
    END IF;
END $$;

-- ============================================================================
-- L. Cross-tenant and actor isolation validation
-- ============================================================================

-- Validate that an auth identity belongs to the expected tenant.
-- This checks the provider_identity's metadata->>'tenant' matches.
CREATE FUNCTION shop.p02_validate_tenant_scope(t text, auth_identity_id text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE tenant_from_identity text;
BEGIN
    SELECT pi.metadata->>'tenant' INTO tenant_from_identity
    FROM public.provider_identity pi
    JOIN public.auth_identity ai ON ai.id = pi.auth_identity_id
    WHERE ai.id = auth_identity_id AND pi.deleted_at IS NULL
    LIMIT 1;

    IF tenant_from_identity IS NULL OR tenant_from_identity <> t THEN
        PERFORM shop.api_error(403, 'not_allowed',
            'Access denied: auth identity does not belong to this tenant.');
    END IF;
END $$;

-- Validate actor-type isolation: ensure an identity cannot authenticate
-- as a different actor type than it was registered for.
-- This checks auth_identity.app_metadata->{actor_type}_id exists.
CREATE FUNCTION shop.p02_validate_actor_association(
    actor_type text,
    auth_identity_id text
) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE actor_id text;
DECLARE metadata_key text;
BEGIN
    metadata_key := format('%s_id', actor_type);

    SELECT ai.app_metadata->>metadata_key INTO actor_id
    FROM public.auth_identity ai
    WHERE ai.id = auth_identity_id AND ai.deleted_at IS NULL;

    -- If requireActorAssociation is configured and no actor_id is linked, reject.
    -- For now we always enforce this for parity with the test specs.
    IF actor_id IS NULL THEN
        PERFORM shop.api_error(401, 'unauthorized',
            format('Authentication failed: no %s account is associated with this identity.',
                actor_type));
    END IF;
END $$;

-- ============================================================================
-- M. Idempotency and replay protection
-- ============================================================================

-- Check if a reset password token has already been used (replay detection).
-- Returns true if the token was already consumed.
CREATE FUNCTION shop.p02_check_reset_token_reused(jti text) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE was_used boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM public.auth_password_reset_token
        WHERE jti = $1 AND deleted_at IS NOT NULL
    ) INTO was_used;

    RETURN was_used;
END $$;

-- Validate that a reset token is still valid (not expired, not used).
CREATE FUNCTION shop.p02_validate_reset_token_valid(jti text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE token_record RECORD;
BEGIN
    SELECT * INTO token_record
    FROM public.auth_password_reset_token
    WHERE jti = $1 AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.api_error(401, 'unauthorized',
            'Invalid or expired reset token.');
    END IF;

    IF token_record.expires_at < CURRENT_TIMESTAMP THEN
        -- Mark as deleted to prevent reuse.
        UPDATE public.auth_password_reset_token
        SET deleted_at = CURRENT_TIMESTAMP
        WHERE jti = $1;

        PERFORM shop.api_error(401, 'unauthorized',
            'Reset token has expired.');
    END IF;
END $$;

-- ============================================================================
-- N. Helper: extract and validate JWT-like token structure
-- ============================================================================

-- Validate that a bearer token in the Authorization header is well-formed.
-- Medusa JWTs are base64url-encoded three-part strings.
CREATE FUNCTION shop.p02_validate_bearer_token_format(token text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF token IS NULL OR token = '' THEN
        PERFORM shop.api_error(401, 'unauthorized',
            'Authorization header is missing or empty.');
    END IF;

    -- JWT format: header.payload.signature (three dot-separated parts)
    IF token !~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$' THEN
        PERFORM shop.api_error(401, 'unauthorized',
            'Invalid token format.');
    END IF;
END $$;

-- Revoke permissions on these validation functions from PUBLIC.
-- Only specific API entry points should call them.
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
