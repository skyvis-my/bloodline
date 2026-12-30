SET search_path = market, pg_catalog;

-- Wave 60 row 43: service zones and the geo coverage each one claims.
--
-- `market.service_zones` (52_service_zones.sql) is a bare country label hung on a warehouse row:
-- it has no name beyond its id, no coverage past a single country and no link to
-- `market.location_fulfillment_sets`, which is the record the fulfillment-set routes address. A
-- service zone in this framework owns a list of geo zones, and every geo zone is one of four
-- kinds that narrow a country down to a province, a city or a postal pattern. Those two shapes
-- need their own tables, so this migration adds them instead of widening the legacy one, which
-- `64_featureinfo.sql` and the warehouse readers still depend on.
--
-- Additive only: no column, constraint or row of an existing table or view changes. Both tables
-- hang off a fulfillment set, so a zone cannot outlive the set that carries it.
CREATE TABLE market.fulfillment_service_zones (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    set_id     text    NOT NULL,
    name       text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, set_id) REFERENCES market.location_fulfillment_sets(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (set_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (btrim(name) <> '' AND octet_length(name) BETWEEN 1 AND 512)
);

CREATE INDEX fulfillment_service_zones_set_idx ON market.fulfillment_service_zones (tenant, set_id);

-- A geo zone is one arm of a four-variant union, so the columns that arm does not name stay
-- empty. The check records which columns each kind owns; the handler is what insists a kind's
-- own fields were actually sent, because an empty string is a legal value for them.
CREATE TABLE market.fulfillment_geo_zones (
    tenant            text    NOT NULL,
    id                text    NOT NULL,
    zone_id           text    NOT NULL,
    type              text    NOT NULL CHECK (type IN ('country', 'province', 'city', 'zip')),
    country_code      text    NOT NULL,
    province_code     text    NOT NULL DEFAULT '',
    city              text    NOT NULL DEFAULT '',
    postal_expression text    NOT NULL DEFAULT '',
    metadata          text    NOT NULL DEFAULT '',
    created_at        timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, zone_id) REFERENCES market.fulfillment_service_zones(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (zone_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (country_code COLLATE "C" ~ '^[a-z]{2}\Z'),
    CHECK (octet_length(province_code) <= 64 AND octet_length(city) <= 256),
    CHECK (octet_length(postal_expression) <= 2048 AND octet_length(metadata) <= 4096),
    CHECK (postal_expression = '' OR postal_expression LIKE '{%'),
    CHECK (metadata = '' OR metadata LIKE '{%'),
    CHECK (
        (type = 'country' AND province_code = '' AND city = '' AND postal_expression = '')
        OR (type = 'province' AND city = '' AND postal_expression = '')
        OR (type = 'city' AND postal_expression = '')
        OR type = 'zip'
    )
);

CREATE INDEX fulfillment_geo_zones_zone_idx ON market.fulfillment_geo_zones (tenant, zone_id);
