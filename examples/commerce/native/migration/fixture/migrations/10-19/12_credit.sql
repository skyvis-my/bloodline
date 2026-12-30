
SET search_path = market, pg_catalog;

CREATE TABLE market.credit_accounts (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    subject    text    NOT NULL,
    currency   text    NOT NULL CHECK (currency ~ '^[a-z]{3}$'),
    balance    bigint  NOT NULL DEFAULT 0 CHECK (balance BETWEEN 0 AND 1000000000),
    granted    bigint  NOT NULL DEFAULT 0 CHECK (granted BETWEEN balance AND 1000000000),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, subject, currency),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    FOREIGN KEY (tenant, subject) REFERENCES market.customers(tenant, subject)
);

CREATE TABLE market.credit_activities (
    seq        bigserial PRIMARY KEY,
    tenant     text    NOT NULL,
    account_id text    NOT NULL,
    actor      text    NOT NULL,
    amount     bigint  NOT NULL CHECK (amount > 0),
    note       text    NOT NULL DEFAULT '',
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (btrim(tenant) <> '' AND btrim(account_id) <> '' AND btrim(actor) <> ''),
    CHECK (octet_length(note) <= 512),
    FOREIGN KEY (tenant, account_id) REFERENCES market.credit_accounts(tenant, id)
);

CREATE INDEX credit_activities_account_idx ON market.credit_activities (tenant, account_id, seq);
