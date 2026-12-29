
SET search_path = market, pg_catalog;

CREATE TABLE market.drafts (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    subject    text   NOT NULL,
    status     text   NOT NULL DEFAULT 'open'
             CHECK (status IN ('open', 'completed', 'cancelled')),
    items      jsonb  NOT NULL,
    subtotal   bigint NOT NULL CHECK (subtotal >= 0),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    CHECK (CASE WHEN jsonb_typeof(items) = 'array'
                THEN jsonb_array_length(items) BETWEEN 1 AND 20
                ELSE false END)
);

CREATE INDEX drafts_recent_idx ON market.drafts (tenant, created_at DESC, id);
