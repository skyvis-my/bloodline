CREATE TABLE market.reset_grants (
    tenant text NOT NULL,
    user_id text NOT NULL,
    provider text NOT NULL DEFAULT 'emailpass' CHECK (provider='emailpass'),
    digest bytea NOT NULL UNIQUE,
    expires_at timestamptz NOT NULL,
    issued_by text NOT NULL,
    PRIMARY KEY (tenant,user_id),
    FOREIGN KEY (tenant,user_id,provider) REFERENCES market.user_providers(tenant,user_id,provider) ON DELETE CASCADE
);

CREATE FUNCTION market.consume_reset(t text, account text, grant_token text)
RETURNS boolean LANGUAGE sql AS $$
    WITH redeemed AS (
        DELETE FROM market.reset_grants WHERE tenant=t AND user_id=account
        AND expires_at > clock_timestamp() AND digest=sha256(convert_to(grant_token,'UTF8'))
        RETURNING 1
    ) SELECT EXISTS(SELECT FROM redeemed)
$$;
REVOKE ALL ON FUNCTION market.consume_reset(text,text,text) FROM PUBLIC;
