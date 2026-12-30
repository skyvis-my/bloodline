
SET search_path = market, pg_catalog;

CREATE TABLE market.shipping_rules (
    tenant             text    NOT NULL,
    shipping_option_id text    NOT NULL,
    id                 text    NOT NULL,
    attribute          text    NOT NULL,
    operator           text    NOT NULL,
    value              jsonb   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, shipping_option_id)
        REFERENCES market.shipping_options (tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(shipping_option_id) <> ''),
    CHECK (id COLLATE "C" ~ '^rule_[0-9a-f]{32}\Z'),
    CHECK (attribute IN ('country', 'currency', 'item_total')),
    CHECK ((attribute = 'item_total' AND operator IN ('EQ', 'GT', 'LT'))
        OR (attribute <> 'item_total' AND operator IN ('EQ', 'NE', 'IN', 'NIN'))),
    CHECK (CASE WHEN jsonb_typeof(value) = 'array'
            THEN jsonb_array_length(value) BETWEEN 1 AND 4
            ELSE jsonb_typeof(value) = 'string' END),
    CHECK (octet_length(value::text) BETWEEN 3 AND 40)
);

CREATE INDEX shipping_rules_option ON market.shipping_rules (tenant, shipping_option_id);

CREATE UNIQUE INDEX shipping_rules_condition
    ON market.shipping_rules (tenant, shipping_option_id, attribute, operator, value);
