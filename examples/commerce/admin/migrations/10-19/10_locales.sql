
SET search_path = market, pg_catalog;

CREATE TABLE market.locales (
    tenant text NOT NULL,
    locale text NOT NULL,
    PRIMARY KEY (tenant, locale),
    CHECK (btrim(tenant) <> ''),
    CHECK (locale ~ '^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2}|-[0-9]{3})?$' COLLATE "C")
);
