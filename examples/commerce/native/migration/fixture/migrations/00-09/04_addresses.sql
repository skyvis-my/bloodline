
SET search_path = market, pg_catalog;

CREATE TABLE market.addresses (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    subject    text   NOT NULL,
    name       text   NOT NULL,
    address_name text,
    company text,
    metadata jsonb NOT NULL DEFAULT '{}',
    first_name text,
    last_name text,
    is_default_billing boolean NOT NULL DEFAULT false,
    is_default_shipping boolean NOT NULL DEFAULT false,
    line1 text,
    line2      text   NOT NULL,
    city text,
    state      text   NOT NULL,
    postal text,
    country text,
    phone      text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    CHECK (btrim(name) <> '' AND btrim(line1) <> '' AND btrim(city) <> '' AND btrim(postal) <> ''),
    CHECK (octet_length(name) BETWEEN 1 AND 256 AND octet_length(line1) BETWEEN 1 AND 256
        AND octet_length(line2) BETWEEN 0 AND 256 AND octet_length(city) BETWEEN 1 AND 128
        AND octet_length(state) BETWEEN 0 AND 128 AND octet_length(postal) BETWEEN 1 AND 32
        AND octet_length(phone) BETWEEN 0 AND 32),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$')
);

CREATE INDEX addresses_subject_idx ON market.addresses (tenant, subject, id);
