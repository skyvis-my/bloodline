SET search_path = market, pg_catalog;

-- market.audit is the order trail the commerce flow already writes: who touched which order and
-- when. A request audit log is a different record. It names the actor, the outcome and the HTTP
-- request behind a change, and it must keep the request envelope without ever storing the secret
-- that authenticated it, so it gets its own table instead of more nullable columns on the trail.
CREATE TABLE market.audit_logs (
    id              text PRIMARY KEY,
    tenant          text   NOT NULL,
    actor_type      text   NOT NULL,
    actor_id        text,
    impersonator_id text,
    action          text   NOT NULL,
    resource_type   text   NOT NULL,
    resource_id     text,
    outcome         text   NOT NULL,
    started_at      timestamp with time zone NOT NULL,
    ended_at        timestamp with time zone NOT NULL,
    request         jsonb  NOT NULL,
    request_data    jsonb,
    response_data   jsonb,
    metadata        jsonb,
    CHECK (btrim(tenant) <> '' AND octet_length(tenant) <= 96),
    CHECK (id COLLATE "C" ~ '^audlog_[0-9a-f]{32}$'),
    CHECK (actor_type IN ('user', 'api-key', 'anonymous')),
    CHECK (outcome IN ('succeeded', 'failed', 'denied')),
    CHECK (btrim(action) <> '' AND octet_length(action) <= 128),
    CHECK (btrim(resource_type) <> '' AND octet_length(resource_type) <= 64),
    CHECK (actor_id IS NULL OR (btrim(actor_id) <> '' AND octet_length(actor_id) <= 96)),
    CHECK (impersonator_id IS NULL
        OR (btrim(impersonator_id) <> '' AND octet_length(impersonator_id) <= 96)),
    CHECK (resource_id IS NULL OR (btrim(resource_id) <> '' AND octet_length(resource_id) <= 96)),
    -- An unauthenticated request has no actor to name, and a named secret would leak the token
    -- that was used, so the caller passes the api-key id, never its token.
    CHECK (actor_type <> 'anonymous' OR actor_id IS NULL),
    CHECK (ended_at >= started_at),
    CHECK (jsonb_typeof(request) = 'object' AND request ? 'method' AND request ? 'route'
        AND request ? 'path' AND request ? 'status_code'),
    CHECK (request_data IS NULL OR jsonb_typeof(request_data) = 'object'),
    CHECK (response_data IS NULL OR jsonb_typeof(response_data) = 'object'),
    CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object')
);

-- Reads walk the tenant window newest first, then the closed sets an operator filters on.
CREATE INDEX audit_logs_recent  ON market.audit_logs (tenant, started_at DESC, id DESC);
CREATE INDEX audit_logs_action  ON market.audit_logs (tenant, action, started_at DESC);
CREATE INDEX audit_logs_actor   ON market.audit_logs (tenant, actor_type, started_at DESC);
CREATE INDEX audit_logs_resource ON market.audit_logs (tenant, resource_type, resource_id, started_at DESC);
CREATE INDEX audit_logs_closed  ON market.audit_logs (tenant, outcome, started_at DESC)
    WHERE outcome <> 'succeeded';

-- Every listed field the Admin API exposes, in the shape it answers with. Timestamps leave as
-- UTC wall time so a page reads the same regardless of the database zone.
CREATE FUNCTION market.audit_log_record(l market.audit_logs) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_build_object(
        'id', l.id,
        'started_at', to_char(l.started_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'ended_at', to_char(l.ended_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'actor_type', l.actor_type,
        'actor_id', l.actor_id,
        'impersonator_id', l.impersonator_id,
        'action', l.action,
        'resource_type', l.resource_type,
        'resource_id', l.resource_id,
        'outcome', l.outcome,
        'request', l.request,
        'request_data', l.request_data,
        'response_data', l.response_data,
        'metadata', l.metadata)
$$;

-- keys picks the top level names and subkeys narrows the one nested object the record carries.
-- A caller that asked for no names at all gets nothing back rather than the whole row, so the
-- handler always sends the projection it resolved.
CREATE FUNCTION market.audit_log_document(l market.audit_logs, keys jsonb, subkeys jsonb)
RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN jsonb_typeof(keys) <> 'array' OR jsonb_typeof(subkeys) <> 'array' THEN '{}'::jsonb
        ELSE COALESCE((SELECT jsonb_object_agg(f.key, CASE
                    WHEN f.key = 'request' AND jsonb_array_length(subkeys) > 0
                        THEN (SELECT COALESCE(jsonb_object_agg(r.key, r.value), '{}'::jsonb)
                              FROM jsonb_each(l.request) r
                              WHERE r.key IN (SELECT j.v FROM jsonb_array_elements_text(subkeys) j (v)))
                    ELSE f.value END)
                FROM jsonb_each(market.audit_log_record(l)) f
                WHERE f.key IN (SELECT k.v FROM jsonb_array_elements_text(keys) k (v))), '{}')
    END
$$;

-- The writer keeps the id, so the caller mints it and the shape is enforced here rather than
-- trusted from the middleware. An unusable envelope answers with the word admin.db.command reads
-- back as a refusal instead of storing half a record.
CREATE FUNCTION market.audit_log_write(p_id text, p_tenant text, p_actor_type text,
    p_actor_id text, p_impersonator_id text, p_action text, p_resource_type text,
    p_resource_id text, p_outcome text, p_started_at timestamp with time zone,
    p_ended_at timestamp with time zone, p_request jsonb, p_request_data jsonb,
    p_response_data jsonb, p_metadata jsonb)
RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    kept text;
BEGIN
    IF p_id IS NULL OR p_tenant IS NULL OR p_actor_type IS NULL OR p_action IS NULL
        OR p_resource_type IS NULL OR p_outcome IS NULL OR p_started_at IS NULL
        OR p_ended_at IS NULL OR p_request IS NULL OR p_ended_at < p_started_at
        OR p_id COLLATE "C" !~ '^audlog_[0-9a-f]{32}$' OR btrim(p_tenant) = ''
        OR p_actor_type NOT IN ('user', 'api-key', 'anonymous')
        OR p_outcome NOT IN ('succeeded', 'failed', 'denied')
        OR (p_actor_type = 'anonymous' AND p_actor_id IS NOT NULL)
        OR jsonb_typeof(p_request) <> 'object' OR NOT p_request ? 'method'
        OR NOT p_request ? 'route' OR NOT p_request ? 'path' OR NOT p_request ? 'status_code' THEN
        RETURN 'invalid';
    END IF;
    INSERT INTO market.audit_logs (id, tenant, actor_type, actor_id, impersonator_id, action,
        resource_type, resource_id, outcome, started_at, ended_at, request, request_data,
        response_data, metadata)
    VALUES (p_id, p_tenant, p_actor_type, p_actor_id, p_impersonator_id, p_action,
        p_resource_type, p_resource_id, p_outcome, p_started_at, p_ended_at, p_request,
        p_request_data, p_response_data, p_metadata)
    ON CONFLICT (id) DO NOTHING
    RETURNING id INTO kept;
    IF kept IS NULL THEN
        RETURN 'conflict';
    END IF;
    RETURN kept;
END $$;

REVOKE ALL ON FUNCTION market.audit_log_record(market.audit_logs) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.audit_log_document(market.audit_logs, jsonb, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.audit_log_write(text, text, text, text, text, text, text, text,
    text, timestamp with time zone, timestamp with time zone, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC;
