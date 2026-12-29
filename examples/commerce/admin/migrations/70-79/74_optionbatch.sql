
SET search_path = market, pg_catalog;

CREATE TABLE market.option_defs (
    tenant       text    NOT NULL,
    id           text    NOT NULL,
    is_exclusive boolean NOT NULL DEFAULT false,
    ranks        jsonb   NOT NULL DEFAULT '{}'::jsonb,
    metadata     jsonb   NOT NULL DEFAULT '{}'::jsonb,
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND octet_length(id) BETWEEN 1 AND 64),
    CHECK (id ~ '^[a-z0-9_-]+$'),
    CHECK (jsonb_typeof(ranks) = 'object' AND jsonb_typeof(metadata) = 'object')
);

CREATE TABLE market.option_values (
    tenant     text   NOT NULL,
    option_id  text   NOT NULL,
    value      text   NOT NULL,
    PRIMARY KEY (tenant, option_id, value),
    FOREIGN KEY (tenant, option_id) REFERENCES market.option_defs(tenant, id) ON DELETE CASCADE,
    CHECK (octet_length(value) BETWEEN 1 AND 64)
);

CREATE TABLE market.option_links (
    tenant      text   NOT NULL,
    product_id  text   NOT NULL,
    option_id   text   NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, product_id, option_id),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id) ON DELETE CASCADE,
    FOREIGN KEY (tenant, option_id) REFERENCES market.option_defs(tenant, id),
    CHECK (btrim(tenant) <> '' AND octet_length(product_id) BETWEEN 1 AND 64)
);

CREATE INDEX option_links_option_idx ON market.option_links (tenant, option_id);

CREATE OR REPLACE VIEW market.product_options AS
    SELECT declared.tenant, declared.id, jsonb_agg(declared.value ORDER BY declared.value) AS values
    FROM (
        SELECT v.tenant, pair.key AS id, pair.value AS value
        FROM market.variants v CROSS JOIN LATERAL jsonb_each(v.options) pair
        UNION
        SELECT d.tenant, d.id, to_jsonb(val.value)
        FROM market.option_defs d
        JOIN market.option_values val ON val.tenant = d.tenant AND val.option_id = d.id
    ) declared
    GROUP BY declared.tenant, declared.id;

ALTER TABLE market.option_values ADD COLUMN metadata jsonb NOT NULL DEFAULT '{}';
CREATE FUNCTION market.revise_option(t text, k text, v text, remove_row boolean, body jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    next_value text;
    old_ranks jsonb;
BEGIN
    SELECT ranks INTO old_ranks FROM market.option_defs WHERE tenant=t AND id=k FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF v='' THEN
        IF remove_row THEN
            IF EXISTS (SELECT FROM market.option_links WHERE tenant=t AND option_id=k)
               OR EXISTS (SELECT FROM market.variants WHERE tenant=t AND options ? k)
            THEN RETURN 'conflict'; END IF;
            DELETE FROM market.option_defs WHERE tenant=t AND id=k;
        ELSE
            IF body - 'is_exclusive' - 'metadata' - 'ranks' <> '{}'
                OR jsonb_typeof(body->'is_exclusive') <> 'boolean'
                OR jsonb_typeof(body->'metadata') NOT IN ('object','null')
                OR jsonb_typeof(body->'ranks') <> 'object' THEN RETURN 'invalid'; END IF;
            IF EXISTS (SELECT FROM jsonb_each(body->'ranks') r
                WHERE jsonb_typeof(r.value)<>'number' OR NOT EXISTS
                (SELECT FROM market.option_values o WHERE o.tenant=t AND o.option_id=k AND o.value=r.key))
            THEN RETURN 'invalid'; END IF;
            UPDATE market.option_defs SET is_exclusive=coalesce((body->>'is_exclusive')::boolean,is_exclusive),
                ranks=coalesce(body->'ranks',ranks),
                metadata=CASE WHEN body->'metadata'='null' THEN '{}' ELSE coalesce(body->'metadata',metadata) END
                WHERE tenant=t AND id=k;
        END IF;
    ELSE
        IF NOT EXISTS (SELECT FROM market.option_values WHERE tenant=t AND option_id=k AND value=v)
        THEN RETURN 'missing'; END IF;
        next_value := coalesce(body->>'value',v);
        IF body - 'value' - 'metadata' <> '{}' OR jsonb_typeof(body->'value') <> 'string'
           OR jsonb_typeof(body->'metadata') NOT IN ('object','null') THEN RETURN 'invalid'; END IF;
        IF remove_row OR next_value<>v THEN
            IF EXISTS (SELECT FROM market.variants WHERE tenant=t AND options->>k=v)
            THEN RETURN 'conflict'; END IF;
            IF old_ranks ? v THEN
                UPDATE market.option_defs SET ranks=(old_ranks-v) ||
                  CASE WHEN remove_row THEN '{}'::jsonb ELSE jsonb_build_object(next_value,old_ranks->v) END
                  WHERE tenant=t AND id=k;
            END IF;
        END IF;
        IF remove_row THEN
            DELETE FROM market.option_values WHERE tenant=t AND option_id=k AND value=v;
        ELSE
            UPDATE market.option_values SET value=next_value,
                metadata=CASE WHEN body->'metadata'='null' THEN '{}' ELSE coalesce(body->'metadata',metadata) END
                WHERE tenant=t AND option_id=k AND value=v;
        END IF;
    END IF;
    RETURN 'ok';
EXCEPTION WHEN unique_violation OR foreign_key_violation THEN RETURN 'conflict';
END $$;
