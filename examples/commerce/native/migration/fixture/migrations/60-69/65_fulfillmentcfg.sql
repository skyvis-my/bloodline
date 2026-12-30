
SET search_path = market, pg_catalog;

CREATE TABLE market.fulfillment_providers (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    is_enabled boolean NOT NULL DEFAULT true,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(name) BETWEEN 1 AND 512),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z')
);

CREATE TABLE market.fulfillment_provider_options (
    tenant      text    NOT NULL,
    provider_id text    NOT NULL,
    id          text    NOT NULL,
    label       text    NOT NULL,
    description text    NOT NULL DEFAULT '',
    price_type  text    NOT NULL DEFAULT 'flat'
                CHECK (price_type IN ('flat', 'calculated')),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, provider_id, id),
    FOREIGN KEY (tenant, provider_id) REFERENCES market.fulfillment_providers(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(label) <> '' AND octet_length(label) BETWEEN 1 AND 512),
    CHECK (octet_length(description) <= 1024),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z')
);

CREATE TABLE market.location_fulfillment_providers (
    tenant      text   NOT NULL,
    location_id text   NOT NULL,
    provider_id text   NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, location_id, provider_id),
    FOREIGN KEY (tenant, location_id) REFERENCES market.locations(tenant, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant, provider_id) REFERENCES market.fulfillment_providers(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(location_id) <> '' AND btrim(provider_id) <> ''),
    CHECK (octet_length(location_id) BETWEEN 1 AND 64 AND octet_length(provider_id) BETWEEN 1 AND 64)
);

CREATE INDEX location_fulfillment_providers_provider_idx
    ON market.location_fulfillment_providers (tenant, provider_id);

CREATE TABLE market.location_sales_channels (
    tenant      text   NOT NULL,
    location_id text   NOT NULL,
    channel_id  text   NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, location_id, channel_id),
    FOREIGN KEY (tenant, location_id) REFERENCES market.locations(tenant, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant, channel_id) REFERENCES market.channels(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(location_id) <> '' AND btrim(channel_id) <> ''),
    CHECK (octet_length(location_id) BETWEEN 1 AND 64 AND octet_length(channel_id) BETWEEN 1 AND 64)
);

CREATE INDEX location_sales_channels_channel_idx ON market.location_sales_channels (tenant, channel_id);

CREATE TABLE market.location_fulfillment_sets (
    tenant      text   NOT NULL,
    id          text   NOT NULL,
    location_id text   NOT NULL,
    name        text   NOT NULL,
    type        text   NOT NULL CHECK (type IN ('shipping', 'return')),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, location_id, name),
    FOREIGN KEY (tenant, location_id) REFERENCES market.locations(tenant, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant, id) REFERENCES market.warehouse(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(name) <> '' AND octet_length(name) BETWEEN 1 AND 512),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z')
);

CREATE INDEX location_fulfillment_sets_location_idx ON market.location_fulfillment_sets (tenant, location_id);

CREATE FUNCTION market.fulfillment_providers_install(t text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    found bigint;
BEGIN
    SELECT count(*) INTO found FROM market.fulfillment_providers WHERE tenant = t;
    IF found > 0 THEN RETURN found; END IF;

    INSERT INTO market.fulfillment_providers (tenant, id, name)
    VALUES (t, 'manual_manual', 'Manual Fulfillment')
    ON CONFLICT (tenant, id) DO NOTHING;

    INSERT INTO market.fulfillment_provider_options
        (tenant, provider_id, id, label, description, price_type)
    VALUES (t, 'manual_manual', 'standard_manual_fulfillment', 'Standard Shipping',
            'Fulfilment recorded by hand, with no carrier integration.', 'flat')
    ON CONFLICT (tenant, provider_id, id) DO NOTHING;

    SELECT count(*) INTO found FROM market.fulfillment_providers WHERE tenant = t;
    RETURN found;
END
$$;
