
SET search_path = market, pg_catalog;

CREATE TABLE market.variant_prices (
    tenant        text   NOT NULL,
    variant_id    text   NOT NULL,
    currency_code text   NOT NULL,
    amount        bigint NOT NULL CHECK (amount BETWEEN 0 AND 100000000),
    PRIMARY KEY (tenant, variant_id, currency_code),
    CHECK (btrim(tenant) <> '' AND btrim(variant_id) <> ''),
    CHECK (octet_length(variant_id) BETWEEN 1 AND 64
        AND variant_id COLLATE "C" ~ '^[a-z0-9_-]{1,64}\Z'),
    CHECK (octet_length(currency_code) = 3
        AND currency_code COLLATE "C" ~ '^[a-z]{3}$'),
    FOREIGN KEY (tenant, variant_id) REFERENCES market.variants(tenant, id) ON DELETE CASCADE
);


CREATE FUNCTION market.variant_batch(t text, prod text, data jsonb) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    lane text;
    item jsonb;
    vid text;
    named text[] := '{}';
    choice jsonb;
    combos jsonb[] := '{}';
    doc jsonb;
    result jsonb := '{"created":[],"updated":[],"deleted":[]}';
    invalid CONSTANT jsonb := '"invalid"';
    missing CONSTANT jsonb := '"missing"';
    conflict CONSTANT jsonb := '"conflict"';
BEGIN
    IF jsonb_typeof(data) <> 'object'
        OR data - ARRAY['create','update','delete'] <> '{}'::jsonb THEN
        RETURN invalid;
    END IF;
    SELECT id INTO vid FROM market.products WHERE tenant = t AND id = prod FOR UPDATE;
    IF NOT FOUND THEN RETURN missing; END IF;
    FOREACH lane IN ARRAY ARRAY['delete','update','create'] LOOP
        IF NOT data ? lane THEN CONTINUE; END IF;
        IF jsonb_typeof(data->lane) <> 'array' THEN RETURN invalid; END IF;
        FOR item IN SELECT * FROM jsonb_array_elements(data->lane) LOOP
            IF lane = 'delete' THEN
                IF jsonb_typeof(item) <> 'string' THEN RETURN invalid; END IF;
                vid := item #>> '{}';
                IF vid IS NULL OR vid !~ '^[a-z0-9_-]{1,64}$' OR vid = ANY(named) THEN RETURN invalid; END IF;
                named := array_append(named, vid);
                IF EXISTS (SELECT 1 FROM market.drafts d WHERE d.tenant = t
                        AND d.status IN ('open','editing','requested')
                        AND (d.items @> jsonb_build_array(jsonb_build_object('variant_id',vid))
                          OR coalesce(d.pending->'items','[]'::jsonb)
                             @> jsonb_build_array(jsonb_build_object('variant_id',vid)))) THEN
                    RETURN conflict;
                END IF;
                DELETE FROM market.variants WHERE tenant = t AND product_id = prod AND id = vid;
                IF NOT FOUND THEN RETURN missing; END IF;
                result := jsonb_set(result,'{deleted}', result->'deleted' || item);
            ELSE
                IF jsonb_typeof(item) <> 'object' OR item->>'id' IS NULL THEN RETURN invalid; END IF;
                vid := item->>'id';
                IF vid !~ '^[a-z0-9_-]{1,64}$' OR vid = ANY(named) THEN RETURN invalid; END IF;
                named := array_append(named, vid);
                choice := item->'options';
                IF jsonb_typeof(choice) IS DISTINCT FROM 'object' OR choice = ANY(combos) THEN RETURN invalid; END IF;
                combos := array_append(combos, choice);
                IF lane = 'create' THEN
                    INSERT INTO market.variants(tenant,id,product_id,sku,title,unit_price,options)
                        VALUES (t, vid, prod, item->>'sku', item->>'title',
                            (item->>'unit_price')::bigint, item->'options');
                ELSE
                    UPDATE market.variants SET sku = item->>'sku', title = item->>'title',
                        unit_price = (item->>'unit_price')::bigint, options = item->'options'
                        WHERE tenant = t AND product_id = prod AND id = vid;
                    IF NOT FOUND THEN RETURN missing; END IF;
                END IF;
                IF EXISTS (SELECT 1 FROM market.variants v WHERE v.tenant = t AND v.product_id = prod
                        AND v.id <> vid AND v.options = choice) THEN
                    RETURN conflict;
                END IF;
                DELETE FROM market.variant_prices WHERE tenant = t AND variant_id = vid;
                IF jsonb_typeof(item->'prices') = 'array' THEN
                    IF EXISTS (SELECT FROM jsonb_array_elements(item->'prices') cost
                               WHERE jsonb_typeof(cost) <> 'object') THEN RETURN invalid; END IF;
                    INSERT INTO market.variant_prices(tenant,variant_id,currency_code,amount)
                        SELECT t,vid,cost->>'currency_code',(cost->>'amount')::bigint
                        FROM jsonb_array_elements(item->'prices') cost;
                END IF;
                SELECT jsonb_build_object('id', v.id, 'product_id', v.product_id, 'sku', v.sku,
                        'title', v.title, 'unit_price', v.unit_price, 'options', v.options,
                        'prices', coalesce((SELECT jsonb_agg(
                                    jsonb_build_object('currency_code', p.currency_code, 'amount', p.amount)
                                    ORDER BY p.currency_code)
                                FROM market.variant_prices p
                                WHERE p.tenant = v.tenant AND p.variant_id = v.id), '[]'::jsonb))
                    INTO doc FROM market.variants v WHERE v.tenant = t AND v.id = vid;
                IF doc IS NULL THEN RETURN missing; END IF;
                result := jsonb_set(result, ARRAY[lane||'d'], result->(lane||'d') || doc);
            END IF;
        END LOOP;
    END LOOP;
    IF cardinality(named) = 0 THEN RETURN invalid; END IF;
    RETURN result;
EXCEPTION
    WHEN unique_violation OR foreign_key_violation OR lock_not_available THEN RETURN conflict;
    WHEN check_violation OR null_value_not_allowed OR invalid_text_representation THEN RETURN invalid;
END $$;
