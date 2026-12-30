
SET search_path = market, pg_catalog;

ALTER TABLE market.campaigns
    ADD COLUMN IF NOT EXISTS name text
        CHECK (name IS NULL OR (btrim(name) <> '' AND octet_length(name) <= 255)),
    ADD COLUMN IF NOT EXISTS description text
        CHECK (description IS NULL OR octet_length(description) <= 1024),
    ADD COLUMN IF NOT EXISTS campaign_identifier text
        CHECK (campaign_identifier IS NULL OR (btrim(campaign_identifier) <> ''
            AND octet_length(campaign_identifier) <= 255)),
    ADD COLUMN IF NOT EXISTS starts_at timestamp with time zone,
    ADD COLUMN IF NOT EXISTS ends_at timestamp with time zone,
    ADD COLUMN IF NOT EXISTS created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

UPDATE market.campaigns SET name = title WHERE name IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS campaigns_identifier_idx
    ON market.campaigns (tenant, campaign_identifier)
    WHERE campaign_identifier IS NOT NULL;

CREATE TABLE IF NOT EXISTS market.campaign_budgets (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    campaign_id   text    NOT NULL,
    type          text    NOT NULL CHECK (type IN ('spend', 'usage')),
    amount        bigint  CHECK (amount BETWEEN 0 AND 100000000),
    used          bigint  NOT NULL DEFAULT 0 CHECK (used BETWEEN 0 AND 100000000),
    currency_code text    CHECK (currency_code ~ '^[a-z]{2,8}$' COLLATE "C"),
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, campaign_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(campaign_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(campaign_id) BETWEEN 1 AND 32),
    CHECK ((type = 'spend') = (currency_code IS NOT NULL)),
    FOREIGN KEY (tenant, campaign_id) REFERENCES market.campaigns(tenant, id)
        ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS campaign_budgets_type_idx
    ON market.campaign_budgets (tenant, type, campaign_id);
