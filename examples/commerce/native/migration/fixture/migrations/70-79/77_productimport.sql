
SET search_path = market, pg_catalog;

CREATE TABLE market.product_imports (
    tenant       text    NOT NULL,
    id           text    NOT NULL,
    artifact_id  text    NOT NULL,
    filename     text    NOT NULL,
    mode         text    NOT NULL,
    status       text    NOT NULL,
    actor        text    NOT NULL,
    total        bigint  NOT NULL,
    validated    bigint  NOT NULL,
    chunks       bigint  NOT NULL,
    inserted     bigint  NOT NULL DEFAULT 0,
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    confirmed_at timestamp with time zone,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(artifact_id) <> ''),
    CHECK (octet_length(id) BETWEEN 5 AND 80 AND octet_length(artifact_id) BETWEEN 1 AND 64
        AND octet_length(filename) BETWEEN 1 AND 256 AND octet_length(actor) BETWEEN 1 AND 150),
    CHECK (id COLLATE "C" ~ '^imp_[a-z0-9]+$'),
    CHECK (artifact_id COLLATE "C" ~ '^[a-z0-9_-]+$'),
    CHECK (filename COLLATE "C" !~ '[/\\]'),
    CHECK (mode IN ('whole', 'chunks')),
    CHECK (status IN ('staged', 'confirmed')),
    CHECK (total BETWEEN 1 AND 200),
    CHECK (validated BETWEEN 0 AND total),
    CHECK (chunks = (total + 49) / 50),
    CHECK (inserted BETWEEN 0 AND total),
    CHECK (inserted = 0 OR status = 'confirmed'),
    CHECK ((status = 'confirmed') = (confirmed_at IS NOT NULL))
);

CREATE INDEX product_imports_artifact_idx ON market.product_imports (tenant, artifact_id, created_at DESC);

CREATE INDEX product_imports_recent_idx ON market.product_imports (tenant, created_at DESC, id);

CREATE TABLE market.product_import_rows (
    tenant     text   NOT NULL,
    import_id  text   NOT NULL,
    line       bigint NOT NULL,
    chunk      bigint NOT NULL,
    product_id text   NOT NULL,
    title      text   NOT NULL,
    unit_price bigint NOT NULL,
    stock      bigint NOT NULL,
    state      text   NOT NULL DEFAULT 'staged',
    reason     text   NOT NULL DEFAULT '',
    PRIMARY KEY (tenant, import_id, line),
    FOREIGN KEY (tenant, import_id) REFERENCES market.product_imports (tenant, id) ON DELETE CASCADE,
    CHECK (line BETWEEN 2 AND 201),
    CHECK (chunk = (line - 2) / 50 AND chunk BETWEEN 0 AND 3),
    CHECK (product_id COLLATE "C" ~ '^[a-z0-9_-]+$' AND octet_length(product_id) BETWEEN 1 AND 64),
    CHECK (btrim(title) <> '' AND octet_length(title) BETWEEN 1 AND 512),
    CHECK (unit_price BETWEEN 0 AND 100000000 AND stock BETWEEN 0 AND 1000000),
    CHECK (state IN ('staged', 'skipped', 'inserted')),
    CHECK (reason IN ('', 'exists')),
    CHECK ((state <> 'skipped') = (reason = ''))
);

CREATE INDEX product_import_rows_state_idx ON market.product_import_rows (tenant, import_id, state, line);
