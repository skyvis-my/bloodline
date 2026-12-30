
SET search_path = market, pg_catalog;

CREATE TABLE market.customers (
    tenant     text   NOT NULL,
    subject    text   NOT NULL,
    email      text   NOT NULL,
    has_account boolean NOT NULL DEFAULT true,
    metadata   jsonb NOT NULL DEFAULT '{}',
    company_name text,
    first_name text,
    last_name  text,
    phone      text,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, subject),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(email) <> '')
);

CREATE UNIQUE INDEX guest_email ON market.customers(tenant,lower(email)) WHERE NOT has_account;
