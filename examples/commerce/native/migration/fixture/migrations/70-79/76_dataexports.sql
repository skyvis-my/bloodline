
SET search_path = market, pg_catalog;

CREATE FUNCTION market.export_row(columns text[]) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT string_agg('"' || replace(regexp_replace(coalesce(cell, ''), '[[:cntrl:]]', '', 'g'), '"', '""') || '"',
                      ',' ORDER BY n)
    FROM unnest(columns) WITH ORDINALITY AS field(cell, n)
$$;

CREATE TABLE market.dataexports (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    resource   text   NOT NULL,
    subject    text   NOT NULL,
    format     text   NOT NULL,
    fields     jsonb  NOT NULL,
    filter     jsonb  NOT NULL,
    batch_size bigint NOT NULL,
    row_count  bigint NOT NULL,
    bytes      bigint NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> ''),
    CHECK (octet_length(id) BETWEEN 5 AND 64 AND octet_length(subject) BETWEEN 1 AND 64),
    CHECK (id COLLATE "C" ~ '^exp_[a-z0-9]+$'),
    CHECK (resource IN ('products', 'customers', 'orders', 'inventory')),
    CHECK (format IN ('csv', 'json')),
    CHECK (jsonb_typeof(fields) = 'array' AND jsonb_array_length(fields) BETWEEN 1 AND 16
        AND (replace(fields::text, ', ', ',') COLLATE "C") ~ '^\[("[a-z_]{1,32}"(,"[a-z_]{1,32}")*)?\]$'),
    CHECK (jsonb_typeof(filter) = 'object' AND octet_length(filter::text) BETWEEN 2 AND 512),
    CHECK (batch_size BETWEEN 1 AND 1000),
    CHECK (row_count BETWEEN 0 AND batch_size),
    CHECK (bytes BETWEEN 0 AND 65536)
);

CREATE INDEX dataexports_recent_idx ON market.dataexports (tenant, resource, created_at DESC, id);
