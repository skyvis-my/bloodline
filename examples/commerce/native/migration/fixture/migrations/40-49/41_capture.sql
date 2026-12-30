
SET search_path = market, pg_catalog;

CREATE TABLE market.payment_captures (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    session_id    text    NOT NULL,
    collection_id text    NOT NULL,
    amount        bigint  NOT NULL CHECK (amount >= 0),
    currency      text    NOT NULL,
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, session_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(session_id) <> ''
        AND btrim(collection_id) <> ''),
    CHECK (currency ~ '^[a-z]{3}$'),
    FOREIGN KEY (tenant, session_id) REFERENCES market.payment_sessions(tenant, id),
    FOREIGN KEY (tenant, collection_id) REFERENCES market.payment_collections(tenant, id)
);
