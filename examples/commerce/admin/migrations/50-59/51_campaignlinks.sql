
SET search_path = market, pg_catalog;

CREATE TABLE market.campaign_promotions (
    tenant       text   NOT NULL,
    campaign_id  text   NOT NULL,
    promotion_id text   NOT NULL,
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, campaign_id, promotion_id),
    FOREIGN KEY (tenant, campaign_id) REFERENCES market.campaigns(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, promotion_id) REFERENCES market.price_rules(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(campaign_id) <> '' AND btrim(promotion_id) <> ''),
    CHECK (octet_length(campaign_id) BETWEEN 1 AND 32 AND octet_length(promotion_id) BETWEEN 1 AND 32)
);

CREATE INDEX campaign_promotions_code_idx ON market.campaign_promotions (tenant, promotion_id);
