CREATE TABLE market.upload_grants (
    digest bytea PRIMARY KEY,
    tenant text NOT NULL,
    subject text NOT NULL,
    file_id text NOT NULL,
    originalname text NOT NULL,
    mime_type text NOT NULL,
    size integer NOT NULL CHECK (size BETWEEN 0 AND 2048),
    expires_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP + interval '5 minutes',
    UNIQUE(tenant,file_id)
);
CREATE INDEX upload_grant_expiry ON market.upload_grants(expires_at);
