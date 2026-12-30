
SET search_path = market, pg_catalog;

CREATE TABLE market.user_roles (
    tenant     text    NOT NULL,
    user_id    text    NOT NULL,
    role       text    NOT NULL,
    scope      text    NOT NULL DEFAULT '',
    scope_id   text    NOT NULL DEFAULT '',
    granted_by text    NOT NULL,
    granted_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, user_id, scope, scope_id, role),
    FOREIGN KEY (tenant, user_id) REFERENCES market.users(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(user_id) <> ''),
    CHECK (role COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'),
    CHECK (scope = '' OR scope COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'),
    CHECK ((scope = '') = (scope_id = '')),
    CHECK (scope = '' OR (octet_length(scope_id) BETWEEN 1 AND 64
        AND scope_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]*\Z')),
    CHECK (granted_by COLLATE "C" ~ '^[a-z0-9_-]{1,64}\Z')
);

CREATE TABLE market.user_providers (
    tenant     text    NOT NULL,
    user_id    text    NOT NULL,
    provider   text    NOT NULL,
    linked_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, user_id, provider),
    FOREIGN KEY (tenant, user_id) REFERENCES market.users(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(user_id) <> ''),
    CHECK (provider COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}\Z')
);
