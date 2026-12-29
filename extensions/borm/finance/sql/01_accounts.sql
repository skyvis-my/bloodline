CREATE SCHEMA hp;
SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE accounts (
    tenant text NOT NULL,
    id text NOT NULL,
    currency text NOT NULL,
    balance bigint NOT NULL DEFAULT 0 CHECK (balance >= 0),
    revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
    PRIMARY KEY (tenant, id)
);
