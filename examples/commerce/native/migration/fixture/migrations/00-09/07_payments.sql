
SET search_path = market, pg_catalog;

CREATE TABLE market.payment_collections (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    cart_id    text   NOT NULL,
    version    bigint NOT NULL CHECK (version >= 1),
    currency   text   NOT NULL,
    amount     bigint NOT NULL CHECK (amount >= 0),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, cart_id, version),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(cart_id) <> ''),
    CHECK (currency ~ '^[a-z]{3}$'),
    FOREIGN KEY (tenant, cart_id) REFERENCES market.carts(tenant, id)
);

CREATE TABLE market.payment_sessions (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    collection_id text    NOT NULL,
    provider      text    NOT NULL,
    status        text    NOT NULL DEFAULT 'pending'
                  CHECK (status IN ('pending', 'pending_authorization', 'authorized', 'declined')),
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, collection_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(collection_id) <> ''
        AND btrim(provider) <> ''),
    CHECK (status <> 'authorized' OR provider <> 'offline'),
    FOREIGN KEY (tenant, collection_id) REFERENCES market.payment_collections(tenant, id)
        ON DELETE CASCADE
);
