
SET search_path = market, pg_catalog;

CREATE TABLE market.api_keys (
    tenant      text    NOT NULL,
    id          text    NOT NULL CHECK (id ~ '^pk_[0-9a-f]{32}$'),
    title       text    NOT NULL
                CHECK (octet_length(title) BETWEEN 1 AND 256 AND btrim(title) <> ''),
    type        text    NOT NULL DEFAULT 'publishable' CHECK (type = 'publishable'),
    created_by  text    NOT NULL CHECK (octet_length(created_by) BETWEEN 1 AND 64),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    revoked_at  timestamp with time zone,
    revoked_by  text    CHECK (octet_length(revoked_by) BETWEEN 1 AND 64),
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK ((revoked_at IS NULL) = (revoked_by IS NULL))
);

CREATE TABLE market.api_key_channels (
    tenant      text   NOT NULL,
    key_id      text   NOT NULL,
    channel_id  text   NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, key_id, channel_id),
    FOREIGN KEY (tenant, key_id) REFERENCES market.api_keys(tenant, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant, channel_id) REFERENCES market.channels(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(channel_id) <> ''),
    CHECK (octet_length(channel_id) BETWEEN 1 AND 64)
);

CREATE INDEX api_key_channels_channel_idx ON market.api_key_channels (tenant, channel_id);
