SET search_path = market, pg_catalog;

-- Medusa v2.25.6 admin shipping options are priced documents: a service zone, a
-- shipping profile, a fulfillment provider, an optional type, a price set with
-- per-currency or per-region prices, item_total price rules, free-form option
-- rules and soft deletion. The legacy lane priced one destination through
-- country/currency/amount, and the order side (55_actions, 57_draft_edits,
-- 83_orderactions, ordershipping) still reads those three columns, so a Medusa
-- row mirrors its zone country and its first price into them instead of retiring
-- the columns.
--
-- The mirror columns become nullable because Medusa accepts an option with no
-- prices at all, and an option that has never been priced cannot invent a
-- destination, a currency or a fee.
ALTER TABLE market.shipping_options
    ADD COLUMN IF NOT EXISTS service_zone_id text,
    ADD COLUMN IF NOT EXISTS shipping_profile_id text,
    ADD COLUMN IF NOT EXISTS provider_id text,
    ADD COLUMN IF NOT EXISTS type_id text,
    ADD COLUMN IF NOT EXISTS price_type text,
    ADD COLUMN IF NOT EXISTS price_set_id text,
    ADD COLUMN IF NOT EXISTS data jsonb,
    ADD COLUMN IF NOT EXISTS metadata jsonb,
    ADD COLUMN IF NOT EXISTS is_return boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS deleted_at timestamp with time zone;

ALTER TABLE market.shipping_options
    ALTER COLUMN country DROP NOT NULL,
    ALTER COLUMN currency DROP NOT NULL,
    ALTER COLUMN amount DROP NOT NULL;

-- A row belongs to exactly one lane: the five legacy members or the Medusa
-- members. Half a Medusa row would answer with a document that has neither a
-- zone to price into nor a destination to fall back on.
ALTER TABLE market.shipping_options
    ADD CONSTRAINT option_lane_shape CHECK (
        (service_zone_id IS NULL AND shipping_profile_id IS NULL
            AND provider_id IS NULL AND price_type IS NULL)
        OR (service_zone_id IS NOT NULL AND shipping_profile_id IS NOT NULL
            AND provider_id IS NOT NULL AND price_type IS NOT NULL)),
    ADD CONSTRAINT option_price_type CHECK (
        price_type IS NULL OR price_type IN ('flat','calculated')),
    ADD CONSTRAINT option_zone_bound CHECK (service_zone_id IS NULL
        OR service_zone_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    ADD CONSTRAINT option_profile_bound CHECK (shipping_profile_id IS NULL
        OR octet_length(shipping_profile_id) BETWEEN 1 AND 64),
    ADD CONSTRAINT option_provider_bound CHECK (provider_id IS NULL
        OR (btrim(provider_id) <> '' AND octet_length(provider_id) BETWEEN 1 AND 64)),
    ADD CONSTRAINT option_type_bound CHECK (type_id IS NULL
        OR octet_length(type_id) BETWEEN 1 AND 64),
    ADD CONSTRAINT option_set_bound CHECK (price_set_id IS NULL
        OR octet_length(price_set_id) BETWEEN 1 AND 64),
    ADD CONSTRAINT option_data_object CHECK (
        data IS NULL OR jsonb_typeof(data) = 'object'),
    ADD CONSTRAINT option_metadata_object CHECK (
        metadata IS NULL OR jsonb_typeof(metadata) = 'object');

-- A Medusa option hangs off the service zone the fulfillment-set lane files, and
-- taking that zone down takes its options with it, which is what upstream does.
-- The legacy lane leaves the column empty, so the link binds one lane only.
ALTER TABLE market.shipping_options
    DROP CONSTRAINT IF EXISTS shipping_options_zone_link;
ALTER TABLE market.shipping_options
    ADD CONSTRAINT shipping_options_zone_link FOREIGN KEY (tenant, service_zone_id)
        REFERENCES market.fulfillment_service_zones (tenant, id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS shipping_options_zone
    ON market.shipping_options (tenant, service_zone_id, id)
    WHERE service_zone_id IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS shipping_options_profile
    ON market.shipping_options (tenant, shipping_profile_id, id)
    WHERE shipping_profile_id IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS shipping_options_provider
    ON market.shipping_options (tenant, provider_id, id)
    WHERE provider_id IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS shipping_options_type
    ON market.shipping_options (tenant, type_id, id)
    WHERE type_id IS NOT NULL AND deleted_at IS NULL;

-- Prices. A submitted price carries either a currency or a region; the region's
-- own currency is resolved by the writer, so a price row always states the
-- currency the amount is expressed in. Ordinal keeps the submitted order, which
-- is what decides the mirrored fee the legacy readers still price with.
CREATE TABLE IF NOT EXISTS market.shipping_option_prices (
    tenant             text    NOT NULL,
    id                 text    NOT NULL,
    shipping_option_id text    NOT NULL,
    price_set_id       text,
    currency_code      text    NOT NULL,
    region_id          text,
    amount             bigint  NOT NULL,
    title              text,
    ordinal            integer NOT NULL DEFAULT 0,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at timestamp with time zone,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, shipping_option_id)
        REFERENCES market.shipping_options (tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(shipping_option_id) <> ''),
    CHECK (id COLLATE "C" ~ '^soprice_[0-9a-f]{32}\Z'),
    CHECK (currency_code COLLATE "C" ~ '^[a-z]{3}\Z'),
    CHECK (region_id IS NULL OR octet_length(region_id) BETWEEN 1 AND 64),
    CHECK (amount BETWEEN 0 AND 100000000),
    CHECK (title IS NULL OR octet_length(title) BETWEEN 1 AND 256),
    CHECK (ordinal BETWEEN 0 AND 1000000)
);

CREATE INDEX IF NOT EXISTS shipping_option_prices_option
    ON market.shipping_option_prices (tenant, shipping_option_id, ordinal, id);

-- Item-total rules ride on one price. The region rule Medusa reports beside
-- them is derived from the price row itself, so it is never stored twice and a
-- price that outlives its submitted body keeps exactly the rules it was given.
CREATE TABLE IF NOT EXISTS market.shipping_option_price_rules (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    price_id   text   NOT NULL,
    attribute  text   NOT NULL,
    operator   text   NOT NULL,
    value      text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, price_id)
        REFERENCES market.shipping_option_prices (tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(price_id) <> ''),
    CHECK (id COLLATE "C" ~ '^soprule_[0-9a-f]{32}\Z'),
    CHECK (btrim(attribute) <> ''),
    CHECK (operator IN ('eq','ne','gt','lt','gte','lte')),
    -- An item-total rule holds a number. A region rule is derived by the writer
    -- from the price's own region link, holds that id and always reads eq.
    CHECK (attribute = 'item_total'
        AND value COLLATE "C" ~ '^(0|[1-9][0-9]{0,17})(\.[0-9]{1,9})?\Z'
        OR attribute = 'region_id' AND operator = 'eq'
        AND value COLLATE "C" ~ '^[a-z0-9_-]{1,64}\Z'),
    UNIQUE (tenant, price_id, attribute, operator)
);

-- Option rules. Medusa lets an administrator name any attribute and compare it
-- to a string or a list of strings, so the value is JSON and the operator is the
-- lowercase set the fulfillment rules engine reads. The legacy rule table keeps
-- its uppercase spelling for the store-side lane that still asserts on it.
CREATE TABLE IF NOT EXISTS market.shipping_option_rules (
    tenant             text   NOT NULL,
    id                 text   NOT NULL,
    shipping_option_id text   NOT NULL,
    attribute          text   NOT NULL,
    operator           text   NOT NULL,
    value              jsonb  NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, shipping_option_id)
        REFERENCES market.shipping_options (tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(shipping_option_id) <> ''),
    CHECK (id COLLATE "C" ~ '^sorule_[0-9a-f]{32}\Z'),
    CHECK (btrim(attribute) <> '' AND octet_length(attribute) BETWEEN 1 AND 64),
    CHECK (operator IN ('eq','ne','in','nin','gt','lt','gte','lte')),
    CHECK (jsonb_typeof(value) = 'string'
        OR (jsonb_typeof(value) = 'array' AND jsonb_array_length(value) BETWEEN 1 AND 16
            AND NOT jsonb_path_exists(value, '$[*] ? (@.type() != "string")'))),
    CHECK (octet_length(value::text) BETWEEN 1 AND 4096)
);

CREATE INDEX IF NOT EXISTS shipping_option_rules_option
    ON market.shipping_option_rules (tenant, shipping_option_id, attribute, operator);

-- The documents read by the admin endpoints join a zone, a profile, a provider,
-- a type, prices with their rules and the option rules. Those members live on
-- tables this row does not own, so the columns the owning lane has not been asked
-- for are answered from what is there: a zone reports no metadata and is never
-- soft-deleted, and a provider has no separate update stamp from its own.
ALTER TABLE market.shippingtypes
    ADD COLUMN IF NOT EXISTS deleted_at timestamp with time zone;

-- shipping_option_place(t, id, body) writes one Medusa option from a body the
-- handler has already validated and given ids to. It answers which reference it
-- met, so the handler decides the status and the words.
CREATE OR REPLACE FUNCTION market.shipping_option_place(t text, oid text, body jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    zone record;
    plans jsonb;
    typed text;
    priced text;
BEGIN
    IF t IS NULL OR oid IS NULL OR body IS NULL OR jsonb_typeof(body) <> 'object'
        OR COALESCE(jsonb_typeof(body->'prices'), '') <> 'array'
        OR (body ? 'rules' AND jsonb_typeof(body->'rules') <> 'array')
        OR (body ? 'type' AND jsonb_typeof(body->'type') <> 'object')
        THEN RETURN 'invalid'; END IF;

    -- The zone names the fulfillment set it hangs on, and the country the legacy
    -- lane prices a destination with is the first country the zone covers.
    SELECT fz.set_id, (SELECT gz.country_code FROM market.fulfillment_geo_zones gz
            WHERE gz.tenant = t AND gz.zone_id = fz.id AND gz.type = 'country'
            ORDER BY gz.id LIMIT 1) AS country
        INTO zone
        FROM market.fulfillment_service_zones fz
        WHERE fz.tenant = t AND fz.id = body->>'service_zone_id';
    IF NOT FOUND THEN RETURN 'zone'; END IF;

    IF NOT EXISTS (SELECT 1 FROM market.shipping_profiles sp
        WHERE sp.tenant = t AND sp.id = body->>'shipping_profile_id'
            AND sp.deleted_at IS NULL) THEN RETURN 'profile'; END IF;

    IF NOT EXISTS (SELECT 1 FROM market.location_fulfillment_sets lfs
        JOIN market.location_fulfillment_providers lfp
            ON lfp.tenant = lfs.tenant AND lfp.location_id = lfs.location_id
        JOIN market.fulfillment_providers fp
            ON fp.tenant = lfp.tenant AND fp.id = lfp.provider_id
        WHERE lfs.tenant = t AND lfs.id = zone.set_id
            AND lfp.provider_id = body->>'provider_id' AND fp.is_enabled)
        THEN RETURN 'provider'; END IF;

    priced := COALESCE(body->>'price_set_id',
        'priceset_' || replace(gen_random_uuid()::text, '-', ''));
    typed := body->>'type_id';
    IF body ? 'type' THEN
        typed := COALESCE(body->'type'->>'id',
            'sotype_' || replace(gen_random_uuid()::text, '-', ''));
        INSERT INTO market.shippingtypes(tenant, id, name, kind, code, description)
            VALUES (t, typed, body->'type'->>'label', 'delivery', body->'type'->>'code',
                COALESCE(body->'type'->>'description', ''));
    ELSIF typed IS NULL OR NOT EXISTS (SELECT 1 FROM market.shippingtypes st
        WHERE st.tenant = t AND st.id = typed) THEN RETURN 'type'; END IF;

    -- A region price is quoted in the region's currency; a currency price is
    -- quoted as it was written. Upstream sends no ordinal, so the position in the
    -- array stands in for one when the body leaves it out.
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', COALESCE(p->>'id', 'soprice_' || replace(gen_random_uuid()::text, '-', '')),
            'currency_code', COALESCE(p->>'currency_code', r.currency),
            'region_id', p->>'region_id',
            'amount', p->'amount',
            'ordinal', COALESCE(p->>'ordinal', (pos - 1)::text),
            'rules', COALESCE(worded.rules, '[]'::jsonb))
            ORDER BY COALESCE((p->>'ordinal')::integer, pos)), '[]'::jsonb)
        INTO plans
        FROM jsonb_array_elements(body->'prices') WITH ORDINALITY AS pin (p, pos)
        LEFT JOIN market.regions r ON r.tenant = t AND r.id = p->>'region_id'
        LEFT JOIN LATERAL (
            SELECT jsonb_agg(jsonb_build_object(
                    'id', 'soprule_' || replace(gen_random_uuid()::text, '-', ''),
                    'attribute', q->>'attribute', 'operator', q->>'operator',
                    'value', q->'value') ORDER BY ord) AS rules
                FROM jsonb_array_elements(p->'rules') WITH ORDINALITY AS e (q, ord)
        ) worded ON TRUE;
    IF jsonb_array_length(plans) <> jsonb_array_length(body->'prices')
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(plans) q
            WHERE q->>'currency_code' IS NULL) THEN RETURN 'region'; END IF;

    INSERT INTO market.shipping_options(tenant, id, name, country, currency, amount,
        service_zone_id, shipping_profile_id, provider_id, type_id, price_type,
        price_set_id, data, metadata, is_return)
        VALUES (t, oid, body->>'name', zone.country,
            plans->0->>'currency_code',
            CASE WHEN jsonb_typeof(plans->0->'amount') = 'number'
                THEN (plans->0->>'amount')::bigint ELSE NULL END,
            body->>'service_zone_id', body->>'shipping_profile_id',
            body->>'provider_id', typed, body->>'price_type', priced,
            CASE WHEN jsonb_typeof(body->'data') = 'object' THEN body->'data' END,
            CASE WHEN jsonb_typeof(body->'metadata') = 'object' THEN body->'metadata' END,
            false);

    INSERT INTO market.shipping_option_prices(tenant, id, shipping_option_id,
        price_set_id, currency_code, region_id, amount, ordinal)
        SELECT t, p->>'id', oid, priced, p->>'currency_code',
            p->>'region_id', (p->>'amount')::bigint, (p->>'ordinal')::integer
            FROM jsonb_array_elements(plans) p;

    INSERT INTO market.shipping_option_price_rules(tenant, id, price_id,
        attribute, operator, value)
        SELECT t, q->>'id', p->>'id', q->>'attribute', q->>'operator', q->>'value'
            FROM jsonb_array_elements(plans) p, jsonb_array_elements(p->'rules') q;

    -- A price bound to a region reports that binding as a rule of its own with a
    -- stable id, so the listing reads the rule set Medusa answers with.
    INSERT INTO market.shipping_option_price_rules(tenant, id, price_id,
        attribute, operator, value)
        SELECT s.tenant, 'soprule_' || md5(s.id || '|region'), s.id,
            'region_id', 'eq', s.region_id
            FROM market.shipping_option_prices s
            WHERE s.tenant = t AND s.shipping_option_id = oid
                AND s.region_id IS NOT NULL AND s.deleted_at IS NULL
                AND NOT EXISTS (SELECT 1 FROM market.shipping_option_price_rules e
                    WHERE e.tenant = s.tenant AND e.price_id = s.id
                        AND e.attribute = 'region_id')
        ON CONFLICT (tenant, id) DO NOTHING;

    INSERT INTO market.shipping_option_rules(tenant, id, shipping_option_id,
        attribute, operator, value)
        SELECT t, 'sorule_' || replace(gen_random_uuid()::text, '-', ''), oid,
            q->>'attribute', q->>'operator', q->'value'
            FROM jsonb_array_elements(COALESCE(body->'rules', '[]'::jsonb)) q;

    RETURN 'ok';
EXCEPTION
    WHEN unique_violation THEN RETURN 'duplicate';
    WHEN foreign_key_violation THEN RETURN 'invalid';
    WHEN check_violation THEN RETURN 'invalid';
    WHEN not_null_violation THEN RETURN 'invalid';
    WHEN invalid_text_representation THEN RETURN 'invalid';
    WHEN numeric_value_out_of_range THEN RETURN 'invalid';
END $$;

-- shipping_option_revise(t, id, body) rewrites the members the body names and
-- replaces the prices and the option rules the body lists wholesale: an entry
-- that carries a known id is rewritten, an unknown id is created, and a stored
-- row the body no longer lists is dropped. Ids are assigned by the handler, so
-- one statement can upsert a listed entry and delete the rest.
CREATE OR REPLACE FUNCTION market.shipping_option_revise(t text, oid text, body jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    held record;
    plans jsonb;
    worded jsonb;
    listed text[];
    typed text;
BEGIN
    IF t IS NULL OR oid IS NULL OR body IS NULL OR jsonb_typeof(body) <> 'object'
        OR (body ? 'prices' AND jsonb_typeof(body->'prices') <> 'array')
        OR (body ? 'rules' AND jsonb_typeof(body->'rules') <> 'array')
        OR (body ? 'type' AND jsonb_typeof(body->'type') <> 'object')
        THEN RETURN 'invalid'; END IF;

    SELECT id, service_zone_id, price_set_id INTO held
        FROM market.shipping_options
        WHERE tenant = t AND id = oid AND deleted_at IS NULL
        FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;

    IF body ? 'provider_id' THEN
        IF NOT EXISTS (SELECT 1 FROM market.fulfillment_service_zones sz
            JOIN market.location_fulfillment_sets lfs
                ON lfs.tenant = sz.tenant AND lfs.id = sz.set_id
            JOIN market.location_fulfillment_providers lfp
                ON lfp.tenant = lfs.tenant AND lfp.location_id = lfs.location_id
            JOIN market.fulfillment_providers fp
                ON fp.tenant = lfp.tenant AND fp.id = lfp.provider_id
            WHERE sz.tenant = t AND sz.id = held.service_zone_id
                AND lfp.provider_id = body->>'provider_id' AND fp.is_enabled)
            THEN RETURN 'provider'; END IF;
    END IF;

    IF body ? 'shipping_profile_id' AND NOT EXISTS (SELECT 1 FROM market.shipping_profiles sp
        WHERE sp.tenant = t AND sp.id = body->>'shipping_profile_id'
            AND sp.deleted_at IS NULL) THEN RETURN 'profile'; END IF;

    IF body ? 'type' THEN
        typed := COALESCE(body->'type'->>'id',
            'sotype_' || replace(gen_random_uuid()::text, '-', ''));
        INSERT INTO market.shippingtypes(tenant, id, name, kind, code, description)
            VALUES (t, typed, body->'type'->>'label', 'delivery', body->'type'->>'code',
                COALESCE(body->'type'->>'description', ''))
            ON CONFLICT (tenant, id) DO NOTHING;
    ELSIF body ? 'type_id' THEN
        typed := body->>'type_id';
        IF NOT EXISTS (SELECT 1 FROM market.shippingtypes st
            WHERE st.tenant = t AND st.id = typed) THEN RETURN 'type'; END IF;
    END IF;

    IF body ? 'prices' THEN
        -- A listed id must be this option's own or brand new: a price that
        -- belongs to another option is refused rather than moved here.
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(body->'prices') p
            WHERE p ? 'id' AND EXISTS (SELECT 1 FROM market.shipping_option_prices taken
                WHERE taken.tenant = t AND taken.id = p->>'id'
                    AND taken.shipping_option_id <> oid)) THEN RETURN 'invalid'; END IF;

        IF EXISTS (SELECT 1 FROM jsonb_array_elements(body->'prices') p
            WHERE p->'region_id' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM market.regions r
                WHERE r.tenant = t AND r.id = p->>'region_id')) THEN RETURN 'region'; END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', COALESCE(p->>'id', 'soprice_' || replace(gen_random_uuid()::text, '-', '')),
                'currency_code', COALESCE(p->>'currency_code', r.currency),
                'region_id', p->>'region_id',
                'amount', p->'amount',
                'ordinal', COALESCE(p->>'ordinal', (pos - 1)::text),
                'rules', COALESCE(minted.rules, '[]'::jsonb))
                ORDER BY COALESCE((p->>'ordinal')::integer, pos)), '[]'::jsonb)
            INTO plans
            FROM jsonb_array_elements(body->'prices') WITH ORDINALITY AS rin (p, pos)
            LEFT JOIN market.regions r ON r.tenant = t AND r.id = p->>'region_id'
            LEFT JOIN LATERAL (
                SELECT jsonb_agg(jsonb_build_object(
                        'id', CASE WHEN r->>'id' IS NULL
                            THEN 'soprule_' || replace(gen_random_uuid()::text, '-', '')
                            ELSE r->>'id' END,
                        'attribute', r->>'attribute', 'operator', r->>'operator',
                        'value', r->'value') ORDER BY ord) AS rules
                    FROM jsonb_array_elements(p->'rules') WITH ORDINALITY AS g (r, ord)
            ) minted ON TRUE;
        IF jsonb_array_length(plans) <> jsonb_array_length(body->'prices')
            THEN RETURN 'region'; END IF;

        listed := ARRAY(SELECT q->>'id' FROM jsonb_array_elements(plans) q);

        DELETE FROM market.shipping_option_prices
            WHERE tenant = t AND shipping_option_id = oid
                AND NOT (id = ANY(listed));

        -- An entry that names a stored price and no currency rewrites the amount
        -- only, which is what keeps the region link, and with it the region rule.
        UPDATE market.shipping_option_prices s SET
            amount = COALESCE((q->>'amount')::bigint, s.amount),
            ordinal = COALESCE((q->>'ordinal')::integer, s.ordinal),
            updated_at = CURRENT_TIMESTAMP
            FROM jsonb_array_elements(plans) q
            WHERE s.tenant = t AND s.shipping_option_id = oid AND s.id = q->>'id'
                AND q->>'currency_code' IS NULL;

        INSERT INTO market.shipping_option_prices(tenant, id, shipping_option_id,
            price_set_id, currency_code, region_id, amount, ordinal)
            SELECT t, q->>'id', oid, held.price_set_id, q->>'currency_code',
                q->>'region_id', (q->>'amount')::bigint, (q->>'ordinal')::integer
                FROM jsonb_array_elements(plans) q
                WHERE q->>'currency_code' IS NOT NULL
            ON CONFLICT (tenant, id) DO UPDATE SET
                currency_code = EXCLUDED.currency_code,
                region_id = EXCLUDED.region_id,
                amount = COALESCE(EXCLUDED.amount,
                    market.shipping_option_prices.amount),
                ordinal = EXCLUDED.ordinal,
                updated_at = CURRENT_TIMESTAMP;

        IF EXISTS (SELECT 1 FROM jsonb_array_elements(plans) p,
            jsonb_array_elements(p->'rules') r
            WHERE r ? 'id' AND EXISTS (SELECT 1 FROM market.shipping_option_price_rules taken
                JOIN market.shipping_option_prices owner ON owner.tenant = taken.tenant
                    AND owner.id = taken.price_id
                WHERE taken.tenant = t AND taken.id = r->>'id'
                    AND owner.shipping_option_id <> oid)) THEN RETURN 'invalid'; END IF;

        listed := ARRAY(SELECT r->>'id' FROM jsonb_array_elements(plans) p,
            jsonb_array_elements(p->'rules') r);

        DELETE FROM market.shipping_option_price_rules
            WHERE tenant = t AND price_id IN (SELECT id FROM market.shipping_option_prices
                WHERE tenant = t AND shipping_option_id = oid)
                AND NOT (id = ANY(listed));

        INSERT INTO market.shipping_option_price_rules(tenant, id, price_id,
            attribute, operator, value)
            SELECT t, r->>'id', p->>'id', r->>'attribute', r->>'operator', r->>'value'
                FROM jsonb_array_elements(plans) p, jsonb_array_elements(p->'rules') r
            ON CONFLICT (tenant, id) DO UPDATE SET
                attribute = EXCLUDED.attribute,
                operator = EXCLUDED.operator,
                value = EXCLUDED.value;

    -- A price bound to a region reports that binding as a rule of its own with a
    -- stable id, so the listing reads the rule set Medusa answers with.
    INSERT INTO market.shipping_option_price_rules(tenant, id, price_id,
        attribute, operator, value)
        SELECT s.tenant, 'soprule_' || md5(s.id || '|region'), s.id,
            'region_id', 'eq', s.region_id
            FROM market.shipping_option_prices s
            WHERE s.tenant = t AND s.shipping_option_id = oid
                AND s.region_id IS NOT NULL AND s.deleted_at IS NULL
                AND NOT EXISTS (SELECT 1 FROM market.shipping_option_price_rules e
                    WHERE e.tenant = s.tenant AND e.price_id = s.id
                        AND e.attribute = 'region_id')
        ON CONFLICT (tenant, id) DO NOTHING;
    END IF;

    IF body ? 'rules' THEN
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(body->'rules') q
            WHERE q ? 'id' AND EXISTS (SELECT 1 FROM market.shipping_option_rules taken
                WHERE taken.tenant = t AND taken.id = q->>'id'
                    AND taken.shipping_option_id <> oid)) THEN RETURN 'invalid'; END IF;
        -- A rule this option does not hold is rewritten under its own id, so the
        -- listed set is the set the caller will read back.

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', COALESCE(q->>'id', 'sorule_' || replace(gen_random_uuid()::text, '-', '')),
                'attribute', q->>'attribute', 'operator', q->>'operator', 'value', q->'value')),
                '[]'::jsonb)
            INTO worded
            FROM jsonb_array_elements(body->'rules') q;

        listed := ARRAY(SELECT q->>'id' FROM jsonb_array_elements(worded) q);

        DELETE FROM market.shipping_option_rules
            WHERE tenant = t AND shipping_option_id = oid
                AND NOT (id = ANY(listed));

        INSERT INTO market.shipping_option_rules(tenant, id, shipping_option_id,
            attribute, operator, value)
            SELECT t, q->>'id', oid, q->>'attribute', q->>'operator', q->'value'
                FROM jsonb_array_elements(worded) q
            ON CONFLICT (tenant, id) DO UPDATE SET
                attribute = EXCLUDED.attribute,
                operator = EXCLUDED.operator,
                value = EXCLUDED.value;
    END IF;

    UPDATE market.shipping_options SET
        name = CASE WHEN body ? 'name' THEN body->>'name' ELSE name END,
        price_type = CASE WHEN body ? 'price_type' THEN body->>'price_type' ELSE price_type END,
        provider_id = CASE WHEN body ? 'provider_id' THEN body->>'provider_id' ELSE provider_id END,
        shipping_profile_id = CASE WHEN body ? 'shipping_profile_id'
            THEN body->>'shipping_profile_id' ELSE shipping_profile_id END,
        type_id = CASE WHEN typed IS NOT NULL THEN typed ELSE type_id END,
        price_set_id = CASE WHEN body ? 'price_set_id'
            THEN body->>'price_set_id' ELSE price_set_id END,
        data = CASE WHEN body ? 'data'
            THEN (CASE WHEN jsonb_typeof(body->'data') = 'object' THEN body->'data' END)
            ELSE data END,
        metadata = CASE WHEN body ? 'metadata'
            THEN (CASE WHEN jsonb_typeof(body->'metadata') = 'object' THEN body->'metadata' END)
            ELSE metadata END,
        updated_at = CURRENT_TIMESTAMP
        WHERE tenant = t AND id = oid;

    -- The legacy mirror follows the zone coverage and the first listed price, so
    -- an order that still prices a destination reads the option it was quoted.
    UPDATE market.shipping_options o SET
        country = (SELECT gz.country_code FROM market.fulfillment_geo_zones gz
            WHERE gz.tenant = t AND gz.zone_id = o.service_zone_id AND gz.type = 'country'
            ORDER BY gz.id LIMIT 1),
        currency = (SELECT p.currency_code FROM market.shipping_option_prices p
            WHERE p.tenant = t AND p.shipping_option_id = o.id
            ORDER BY p.ordinal, p.id LIMIT 1),
        amount = (SELECT p.amount FROM market.shipping_option_prices p
            WHERE p.tenant = t AND p.shipping_option_id = o.id
            ORDER BY p.ordinal, p.id LIMIT 1)
        WHERE o.tenant = t AND o.id = oid AND o.service_zone_id IS NOT NULL
            AND EXISTS (SELECT 1 FROM market.shipping_option_prices p
                WHERE p.tenant = t AND p.shipping_option_id = o.id);

    RETURN 'ok';
EXCEPTION
    WHEN foreign_key_violation THEN RETURN 'invalid';
    WHEN check_violation THEN RETURN 'invalid';
    WHEN not_null_violation THEN RETURN 'invalid';
    WHEN unique_violation THEN RETURN 'duplicate';
    WHEN invalid_text_representation THEN RETURN 'invalid';
    WHEN numeric_value_out_of_range THEN RETURN 'invalid';
END $$;
