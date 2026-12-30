
SET search_path = market, pg_catalog;

CREATE TABLE market.invites (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    email      text    NOT NULL,
    role       text    NOT NULL
             CHECK (role IN ('admin', 'staff', 'viewer')),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    sent_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(email) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(email) BETWEEN 1 AND 320),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]*$'),
    CHECK (email COLLATE "C" ~ '^[^@[:cntrl:][:space:]]+@[^@[:cntrl:][:space:]]+\.[^@[:cntrl:][:space:]]+$')
);
