
SET search_path = market, pg_catalog;

CREATE TABLE market.users (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    email      text    NOT NULL,
    first_name text,
    last_name  text,
    role       text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(email) <> '' AND btrim(role) <> ''),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]{1,64}$'),
    CHECK (role COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}$'),
    CHECK (octet_length(email) BETWEEN 1 AND 254 AND email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    CHECK (first_name IS NULL OR (btrim(first_name) <> '' AND octet_length(first_name) <= 128)),
    CHECK (last_name IS NULL OR (btrim(last_name) <> '' AND octet_length(last_name) <= 128))
);
