-- p18_identity admin: credential-material projection guard (lane, LOADED path).
--
-- native/install.sh loads native/admin/*/*.sql but SKIPS native/admin/p[0-9][0-9]_* (only p13 and
-- p19 pass), so the credential helpers in native/admin/p02_auth and native/admin/p18_identity never
-- reach a run.sh schema. This lane file lives in a loaded directory and self-contains two pure
-- functions, so a route handler in a live path can call them. It creates no relation and references
-- no table, so it is neutral to native/checks/storage.sql (which forbids only relkind r/p/m/f in the
-- shop namespace) and to ON_ERROR_STOP=1 install; plpgsql resolves the recursive name at runtime.
--
-- Contract: given a response document about to leave the admin identity surface, raise (fail closed)
-- if any credential key appears at any depth; otherwise return the document unchanged. Upstream only
-- ever mints a SHA-256 digest on the reset path, so a bare 64-hex field is also treated as a leak.

CREATE OR REPLACE FUNCTION shop.lane_identity_has_credential(document jsonb)
RETURNS boolean
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    credential_key constant text[] := ARRAY[
        'token', 'tokens', 'token_hash', 'token_digest', 'secret', 'secrets',
        'api_key', 'apikey', 'password', 'password_hash', 'password_digest',
        'password_reset_token', 'reset_token', 'mfa_secret', 'totp_secret',
        'provider_token', 'refresh_token'
    ];
    probe text;
    child jsonb;
BEGIN
    IF document IS NULL THEN
        RETURN false;
    END IF;
    IF jsonb_typeof(document) = 'object' THEN
        FOR probe IN SELECT jsonb_object_keys(document) LOOP
            IF lower(probe) = ANY (credential_key) THEN
                RETURN true;
            END IF;
            IF lower(probe) = 'digest' AND document ->> probe ~ '^[0-9a-f]{64}$' THEN
                RETURN true;
            END IF;
            IF shop.lane_identity_has_credential(document -> probe) THEN
                RETURN true;
            END IF;
        END LOOP;
    ELSIF jsonb_typeof(document) = 'array' THEN
        FOR child IN SELECT jsonb_array_elements(document) LOOP
            IF shop.lane_identity_has_credential(child) THEN
                RETURN true;
            END IF;
        END LOOP;
    END IF;
    RETURN false;
END $$;

CREATE OR REPLACE FUNCTION shop.lane_identity_assert(document jsonb)
RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF document IS NOT NULL AND shop.lane_identity_has_credential(document) THEN
        RAISE EXCEPTION 'credential material in admin identity projection'
            USING ERRCODE = 'raise_exception';
    END IF;
    RETURN document;
END $$;
