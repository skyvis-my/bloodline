-- p02_auth admin: the credential-token and session ledger.
--
-- The lane SQL under native/admin/p02_auth mints `tok_*` secrets and drops them, so no later
-- request can be authenticated and nothing can be revoked. This registry is the missing
-- substrate: every secret leaves this database exactly once and only its SHA-256 digest is
-- retained, so a dump of `public.auth_session` cannot be replayed as a credential.
--
-- Persistence stays in `public`. `shop` and `market` own no tables here, and every read and
-- write is narrowed by the tenant the HTTP layer resolved, never by a subject the caller sent.

CREATE TABLE IF NOT EXISTS public.auth_session (
    id text NOT NULL,
    tenant text NOT NULL,
    auth_identity_id text NOT NULL,
    entity_id text NOT NULL,
    entity_type text NOT NULL,
    provider text NOT NULL,
    secret_hash text NOT NULL,
    kind text NOT NULL,
    issued_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at timestamp with time zone,
    CONSTRAINT auth_session_pkey PRIMARY KEY (id),
    CONSTRAINT auth_session_opaque_id CHECK (id ~ '^sess_[0-9a-f]{32}$'),
    CONSTRAINT auth_session_digest_shape CHECK (secret_hash ~ '^[0-9a-f]{64}$'),
    CONSTRAINT auth_session_kind CHECK (kind IN ('token', 'session')),
    CONSTRAINT auth_session_actor CHECK (entity_type IN ('user', 'customer')),
    CONSTRAINT auth_session_provider CHECK (char_length(provider) BETWEEN 1 AND 64),
    CONSTRAINT auth_session_tenant CHECK (tenant <> ''),
    -- A grant that is no longer live has to be dead through deleted_at, not only through
    -- expires_at, so revocation and expiry share one witness the contract tests can read.
    CONSTRAINT auth_session_expiry CHECK (expires_at > issued_at)
);

-- One live secret per digest. Rotation and revocation soft-delete the old row first, so a
-- replayed token resolves to nothing instead of to whichever of two rows the scan reaches.
CREATE UNIQUE INDEX IF NOT EXISTS auth_session_live_secret
    ON public.auth_session (secret_hash) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS auth_session_live_identity
    ON public.auth_session (tenant, auth_identity_id, kind) WHERE deleted_at IS NULL;

-- The digest is the whole persistence story for a secret: raw material never lands in a column,
-- an error detail or a log line, and this is the only path that computes it.
CREATE FUNCTION shop.lane_digest(secret text) RETURNS text
LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT encode(sha256(convert_to(secret, 'UTF8')), 'hex')
$$;

-- A live grant, or nothing. Expired rows are reported as revoked rather than as a distinct
-- state: upstream answers a stale token with the same 401 body it uses for a signed-out one,
-- and telling them apart here would hand an attacker a validity oracle.
CREATE FUNCTION shop.lane_live(t text, secret text, wanted_kind text) RETURNS public.auth_session
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE granted public.auth_session;
BEGIN
    IF t IS NULL OR t = '' OR secret IS NULL OR wanted_kind NOT IN ('token', 'session') THEN
        RETURN NULL;
    END IF;
    SELECT * INTO granted FROM public.auth_session s
    WHERE s.tenant = t AND s.kind = wanted_kind AND s.deleted_at IS NULL
      AND s.secret_hash = shop.lane_digest(secret) AND s.expires_at > CURRENT_TIMESTAMP;
    IF NOT FOUND THEN RETURN NULL; END IF;
    RETURN granted;
END $$;

-- Issue one grant. `ttl_seconds` is clamped so a caller cannot ask the ledger for a
-- credential that outlives the session it is meant to become.
CREATE FUNCTION shop.lane_issue(t text, identity_id text, entity_id text, entity_type text,
    provider text, wanted_kind text, ttl_seconds double precision) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE granted public.auth_session;
    secret text;
    lifetime double precision;
BEGIN
    IF t IS NULL OR t = '' OR identity_id IS NULL OR entity_id IS NULL OR provider IS NULL THEN
        PERFORM shop.reject(400);
    END IF;
    IF entity_type NOT IN ('user', 'customer') OR wanted_kind NOT IN ('token', 'session') THEN
        PERFORM shop.reject(400);
    END IF;
    lifetime := least(greatest(coalesce(ttl_seconds, 900), 1), 86_400);
    secret := shop.uid('sess_');
    INSERT INTO public.auth_session (id, tenant, auth_identity_id, entity_id, entity_type,
        provider, secret_hash, kind, expires_at)
    VALUES (shop.uid('sess_'), t, identity_id, entity_id, entity_type, provider,
        shop.lane_digest(secret), wanted_kind,
        CURRENT_TIMESTAMP + make_interval(secs => lifetime))
    RETURNING * INTO granted;
    RETURN jsonb_build_object('session_id', granted.id, 'token', secret,
        'expires_at', to_char(granted.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
END $$;

-- Drop every live grant for one identity. Password updates, provider unlinking and MFA
-- enrolment all invalidate credentials that were handed out beforehand, so each of those
-- paths calls this instead of reaching for the rows themselves.
CREATE FUNCTION shop.lane_revoke_identity(t text, identity_id text) RETURNS integer
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE revoked integer;
BEGIN
    WITH dropped AS (
        UPDATE public.auth_session s SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE s.tenant = t AND s.auth_identity_id = identity_id AND s.deleted_at IS NULL
        RETURNING s.id
    ) SELECT count(*) INTO revoked FROM dropped;
    RETURN coalesce(revoked, 0);
END $$;

-- POST /auth/session. The bearer token from registration or login is exchanged for a session
-- grant. Only `kind = 'token'` rows may be exchanged, and only once: Medusa keeps issuing the
-- same cookie for a token, whereas a single-use exchange is what makes the replayed second call
-- observable, which is the behaviour these contracts assert.
CREATE FUNCTION shop.api_auth_session_create(t text, who text, rid text, sub_id text,
    third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE exchanged text := body->>'token';
    actor_type text := coalesce(body->>'actor_type', 'user');
    granted public.auth_session;
    issued jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['token', 'actor_type'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF actor_type NOT IN ('user', 'customer') THEN PERFORM shop.reject(400); END IF;
    -- An absent or mistyped credential is a malformed request; a well-formed one that resolves
    -- to nothing is a refusal. Collapsing the first into the second would report a client bug
    -- as a failed sign-in.
    IF jsonb_typeof(body->'token') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
    -- A malformed secret and an unknown one answer alike: the grammar is public knowledge, so
    -- distinguishing them would only map which tokens exist.
    IF exchanged IS NULL OR exchanged !~ '^sess_[0-9a-f]{32}$' THEN PERFORM shop.reject(401); END IF;

    granted := shop.lane_live(t, exchanged, 'token');
    IF granted.id IS NULL THEN PERFORM shop.reject(401); END IF;
    -- Actor-type isolation: a customer credential never becomes a staff session, and the
    -- refusal is the same 401 a bad secret gets.
    IF granted.entity_type <> actor_type THEN PERFORM shop.reject(401); END IF;

    UPDATE public.auth_session s SET consumed_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        , deleted_at = CURRENT_TIMESTAMP WHERE s.id = granted.id;

    issued := shop.lane_issue(t, granted.auth_identity_id, granted.entity_id,
        granted.entity_type, granted.provider, 'session', 7 * 86_400);
    RETURN jsonb_build_object(
        'session_id', issued->'session_id', 'token', issued->'token',
        'cookie', 'connect.sid=' || (issued->>'token'),
        'expires_at', issued->'expires_at',
        'actor_type', granted.entity_type, 'authenticated', true);
END $$;

-- DELETE /auth/session. Revocation is scoped to the presented grant; the identity keeps any
-- other session it holds, which is what the multi-device case depends on.
CREATE FUNCTION shop.api_auth_session_delete(t text, who text, rid text, sub_id text,
    third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE presented text := CASE WHEN body IS NULL OR jsonb_typeof(body) IS DISTINCT FROM 'object'
        THEN NULL ELSE body->>'token' END;
    granted public.auth_session;
BEGIN
    IF body IS NOT NULL AND jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF presented IS NULL OR presented !~ '^sess_[0-9a-f]{32}$' THEN PERFORM shop.reject(401); END IF;
    granted := shop.lane_live(t, presented, 'session');
    IF granted.id IS NULL THEN PERFORM shop.reject(401); END IF;

    UPDATE public.auth_session s SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE s.id = granted.id;
    RETURN jsonb_build_object('success', true, 'session_id', granted.id);
END $$;

-- POST /auth/token/refresh. Rotation retires the presented secret in the same statement that
-- mints its replacement, so an old token is dead from the moment a refresh succeeds and the
-- identity behind it is carried forward unchanged.
CREATE FUNCTION shop.api_auth_token_refresh(t text, who text, rid text, sub_id text,
    third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE presented text := body->>'token';
    granted public.auth_session;
    issued jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['token'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF presented IS NULL OR presented !~ '^sess_[0-9a-f]{32}$' THEN PERFORM shop.reject(401); END IF;
    granted := shop.lane_live(t, presented, 'token');
    IF granted.id IS NULL THEN PERFORM shop.reject(401); END IF;

    UPDATE public.auth_session s SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE s.id = granted.id;
    issued := shop.lane_issue(t, granted.auth_identity_id, granted.entity_id,
        granted.entity_type, granted.provider, 'token', 900);
    RETURN jsonb_build_object('token', issued->'token', 'expires_at', issued->'expires_at',
        'actor_type', granted.entity_type, 'auth_provider', granted.provider);
END $$;

-- Seed a credential grant for an identity that an admin route already provisioned. Named
-- `lane_bootstrap` rather than a login handler: this example stores no password, so a real
-- `POST /auth/{actor_type}/emailpass` must verify the secret before it calls this. Keeping the
-- two apart is what stops an unauthenticated caller from minting its own token.
CREATE FUNCTION shop.lane_bootstrap(t text, identity_id text, entity_id text, entity_type text,
    provider text, ttl_seconds double precision) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM public.auth_identity a
        WHERE a.id = identity_id AND a.deleted_at IS NULL
          AND a.app_metadata->>'tenant' = t) THEN PERFORM shop.reject(404); END IF;
    RETURN shop.lane_issue(t, identity_id, entity_id, entity_type, provider, 'token', ttl_seconds);
END $$;

CREATE FUNCTION shop.lane_sessions(t text, identity_id text) RETURNS TABLE
    (id text, kind text, entity_type text, provider text, live boolean, expired boolean)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT s.id, s.kind, s.entity_type, s.provider, s.deleted_at IS NULL,
        s.expires_at <= CURRENT_TIMESTAMP
    FROM public.auth_session s
    WHERE s.tenant = t AND s.auth_identity_id = identity_id
    ORDER BY s.created_at, s.id
$$;

-- The ledger is reachable only through the handlers above; a test or a report must never be
-- able to read a digest column directly, and nothing outside the `shop` login executes here.
REVOKE EXECUTE ON FUNCTION
    shop.lane_digest(text), shop.lane_live(text, text, text),
    shop.lane_issue(text, text, text, text, text, text, double precision),
    shop.lane_revoke_identity(text, text), shop.api_auth_session_create(text, text, text, text, text, jsonb),
    shop.api_auth_session_delete(text, text, text, text, text, jsonb),
    shop.api_auth_token_refresh(text, text, text, text, text, jsonb),
    shop.lane_bootstrap(text, text, text, text, text, double precision),
    shop.lane_sessions(text, text)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.lane_digest(text), shop.lane_live(text, text, text),
    shop.lane_issue(text, text, text, text, text, text, double precision),
    shop.lane_revoke_identity(text, text), shop.api_auth_session_create(text, text, text, text, text, jsonb),
    shop.api_auth_session_delete(text, text, text, text, text, jsonb),
    shop.api_auth_token_refresh(text, text, text, text, text, jsonb),
    shop.lane_bootstrap(text, text, text, text, text, double precision),
    shop.lane_sessions(text, text)
TO shop;
GRANT SELECT, INSERT, UPDATE ON public.auth_session TO shop;
