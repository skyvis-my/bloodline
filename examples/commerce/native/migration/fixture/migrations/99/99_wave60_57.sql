SET search_path = market, pg_catalog;

-- The Admin variant endpoints answer per variant: what it costs in each currency and region, whether
-- it is tracked and by which items, and when the record last changed. The first three answers already
-- live in variant_prices, quantity_prices and variant_inventory, so the row keeps its own timestamps
-- and one document function renders all of them. Without it each endpoint invented a narrower variant
-- and a patch could not tell a caller which fields it had touched. Tracking is answered by the links
-- themselves rather than a flag, so enabling it twice cannot report a state the link table does not
-- hold, and an item keeps its shipping answer because a variant that starts being tracked needs one.
ALTER TABLE market.variants ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP;
ALTER TABLE market.variants ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP;
ALTER TABLE market.products ADD COLUMN IF NOT EXISTS requires_shipping boolean NOT NULL DEFAULT true;

CREATE FUNCTION market.variant_touch() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END $$;

CREATE TRIGGER variant_touch BEFORE UPDATE ON market.variants
    FOR EACH ROW EXECUTE FUNCTION market.variant_touch();

CREATE FUNCTION market.variant_document(v market.variants) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, market AS $$
    SELECT jsonb_build_object(
        'id', v.id,
        'product_id', v.product_id,
        'title', v.title,
        'sku', v.sku,
        'unit_price', v.unit_price,
        'options', v.options,
        'allow_backorder', v.allow_backorder,
        'manage_inventory', EXISTS (SELECT 1 FROM variant_inventory l
            WHERE l.tenant = v.tenant AND l.variant_id = v.id),
        'created_at', v.created_at,
        'updated_at', v.updated_at,
        'inventory_items', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                    'id', l.inventory_item_id,
                    'variant_id', l.variant_id,
                    'inventory_item_id', l.inventory_item_id,
                    'required_quantity', l.required_quantity,
                    'created_at', l.created_at,
                    'inventory', jsonb_build_object(
                        'id', i.id, 'sku', i.id, 'title', i.title,
                        'unit_of_measure', i.unit_of_measure,
                        'requires_shipping', i.requires_shipping,
                        'manage_inventory', i.manage_inventory))
                    ORDER BY l.inventory_item_id)
                FROM variant_inventory l JOIN products i
                    ON i.tenant = l.tenant AND i.id = l.inventory_item_id
                WHERE l.tenant = v.tenant AND l.variant_id = v.id), '[]'::jsonb),
        'prices', COALESCE((SELECT jsonb_agg(price ORDER BY price->>'currency_code', price->>'min_quantity')
                FROM (
                    SELECT jsonb_build_object('currency_code', 'usd', 'variant_id', p.variant_id,
                            'amount', round(p.amount / 100.0, 2), 'min_quantity', p.minimum,
                            'max_quantity', p.maximum)
                        || CASE WHEN p.region_id IS NULL THEN '{}'::jsonb
                                ELSE jsonb_build_object('rules', jsonb_build_object('region_id', p.region_id))
                           END AS price
                        FROM quantity_prices p
                        WHERE p.tenant = v.tenant AND p.variant_id = v.id AND p.list_id IS NULL
                    UNION ALL
                    SELECT jsonb_build_object('currency_code', c.currency_code, 'variant_id', c.variant_id,
                            'amount', c.amount)
                        FROM variant_prices c
                        WHERE c.tenant = v.tenant AND c.variant_id = v.id
                ) priced), '[]'::jsonb));
$$;

-- A patch carries any subset of the writable fields, so every branch is guarded before it reads and
-- the record is locked through its product first: the same order the batch writer takes, so a variant
-- patch and a batch on the same product cannot cross.
CREATE FUNCTION market.variant_edit(t text, prod text, vid text, data jsonb) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog, market AS $$
DECLARE
    price jsonb;
    cents bigint;
    amount bigint;
    handle text;
    held boolean;
BEGIN
    IF jsonb_typeof(data) <> 'object' OR data = '{}'::jsonb
        OR data - ARRAY['title','sku','unit_price','options','allow_backorder',
                        'manage_inventory','prices'] <> '{}'::jsonb THEN
        RETURN 'invalid';
    END IF;
    IF data ? 'title' AND (jsonb_typeof(data->'title') <> 'string'
        OR octet_length(btrim(data->>'title')) NOT BETWEEN 1 AND 512) THEN RETURN 'invalid'; END IF;
    IF data ? 'sku' AND (jsonb_typeof(data->'sku') <> 'string'
        OR octet_length(btrim(data->>'sku')) NOT BETWEEN 1 AND 64) THEN RETURN 'invalid'; END IF;
    IF data ? 'unit_price' AND (jsonb_typeof(data->'unit_price') <> 'number'
        OR (data->>'unit_price') COLLATE "C" !~ '^(0|[1-9][0-9]{0,8})\Z') THEN RETURN 'invalid'; END IF;
    IF data ? 'options' AND (jsonb_typeof(data->'options') <> 'object'
        OR data->'options' = '{}'::jsonb
        OR octet_length(data->>'options') > 1024
        OR (SELECT count(*) FROM jsonb_object_keys(data->'options')) > 16) THEN RETURN 'invalid'; END IF;
    IF data ? 'allow_backorder' AND jsonb_typeof(data->'allow_backorder') <> 'boolean' THEN RETURN 'invalid'; END IF;
    IF data ? 'manage_inventory' AND jsonb_typeof(data->'manage_inventory') <> 'boolean' THEN RETURN 'invalid'; END IF;
    IF data ? 'prices' AND (jsonb_typeof(data->'prices') <> 'array'
        OR jsonb_array_length(data->'prices') > 8) THEN RETURN 'invalid'; END IF;

    PERFORM 1 FROM products WHERE tenant = t AND id = prod FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    PERFORM 1 FROM variants WHERE tenant = t AND product_id = prod AND id = vid FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;

    -- One option map per variant is what makes a variant addressable inside its product, and a sku is
    -- unique across the tenant, so both answers are given before anything is written.
    IF data ? 'options' AND EXISTS (SELECT 1 FROM variants s WHERE s.tenant = t
            AND s.product_id = prod AND s.id <> vid AND s.options = data->'options') THEN
        RETURN 'conflict';
    END IF;
    IF data ? 'sku' AND EXISTS (SELECT 1 FROM variants s WHERE s.tenant = t
            AND s.sku = btrim(data->>'sku') AND s.id <> vid) THEN
        RETURN 'conflict';
    END IF;

    UPDATE variants SET
        title = CASE WHEN data ? 'title' THEN btrim(data->>'title') ELSE title END,
        sku = CASE WHEN data ? 'sku' THEN btrim(data->>'sku') ELSE sku END,
        unit_price = CASE WHEN data ? 'unit_price' THEN (data->>'unit_price')::bigint ELSE unit_price END,
        options = CASE WHEN data ? 'options' THEN data->'options' ELSE options END,
        allow_backorder = CASE WHEN data ? 'allow_backorder'
            THEN (data->>'allow_backorder')::boolean ELSE allow_backorder END
        WHERE tenant = t AND product_id = prod AND id = vid;

    -- The array replaces the variant's own prices: a currency or region the patch leaves out is gone,
    -- exactly as it is when the variant is created with a different price set.
    IF data ? 'prices' THEN
        DELETE FROM quantity_prices WHERE tenant = t AND variant_id = vid AND list_id IS NULL;
        DELETE FROM variant_prices WHERE tenant = t AND variant_id = vid;
        FOR price IN SELECT value FROM jsonb_array_elements(data->'prices') LOOP
            IF jsonb_typeof(price) <> 'object'
                OR price - ARRAY['currency_code','amount','rules','min_quantity','max_quantity'] <> '{}'::jsonb
                OR jsonb_typeof(price->'currency_code') <> 'string'
                OR (price->>'currency_code') COLLATE "C" !~ '^[a-z]{3}\Z'
                OR jsonb_typeof(price->'amount') <> 'number' THEN RETURN 'invalid'; END IF;
            IF price->>'currency_code' = 'usd' THEN
                -- A region rule names a region: the price record keeps that name as a foreign key, so an
                -- unknown region is answered as the bad input it is instead of aborting the statement.
                IF price ? 'rules' AND NOT EXISTS (SELECT 1 FROM regions r
                        WHERE r.tenant = t AND r.id = price#>>'{rules,region_id}') THEN
                    RETURN 'invalid';
                END IF;
                IF NOT market.put_tier(t,vid,NULL,price) THEN RETURN 'invalid'; END IF;
            ELSIF price ?| ARRAY['rules','min_quantity','max_quantity'] THEN
                RETURN 'invalid';
            ELSE
                amount := (price->>'amount')::bigint;
                IF amount NOT BETWEEN 0 AND 100000000 THEN RETURN 'invalid'; END IF;
                INSERT INTO variant_prices(tenant,variant_id,currency_code,amount)
                    VALUES (t,vid,price->>'currency_code',amount)
                    ON CONFLICT (tenant,variant_id,currency_code) DO UPDATE SET amount = EXCLUDED.amount;
            END IF;
        END LOOP;
        -- The plain usd tier is the variant's price, so it moves with the patch that sets it.
        SELECT p.amount INTO cents FROM quantity_prices p WHERE p.tenant = t AND p.variant_id = vid
            AND p.list_id IS NULL AND p.region_id IS NULL AND p.minimum = 1 AND p.maximum IS NULL;
        IF cents IS NOT NULL THEN
            UPDATE variants SET unit_price = cents WHERE tenant = t AND id = vid;
        END IF;
    END IF;

    IF data ? 'manage_inventory' THEN
        IF (data->>'manage_inventory')::boolean THEN
            SELECT EXISTS (SELECT 1 FROM variant_inventory l
                WHERE l.tenant = t AND l.variant_id = vid) INTO held;
            IF NOT held THEN
                SELECT btrim(v.sku) INTO handle FROM variants v WHERE v.tenant = t AND v.id = vid;
                -- A sku names its item, so the item is created under it. Where that record already
                -- belongs to a live product the link falls back to a generated handle instead of
                -- drawing stock and holds onto an unrelated product.
                IF handle IS NULL OR octet_length(handle) > 64 OR handle = prod OR EXISTS (SELECT 1 FROM products p
                        WHERE p.tenant = t AND p.id = handle AND p.publication <> 'draft') THEN
                    handle := 'inv_'||replace(gen_random_uuid()::text,'-','');
                END IF;
                INSERT INTO products(tenant,id,title,unit_price,stock,publication,
                        manage_inventory,requires_shipping)
                    SELECT t,handle,v.title,0,0,'draft',true,true FROM variants v
                    WHERE v.tenant = t AND v.id = vid
                    ON CONFLICT (tenant,id) DO NOTHING;
                INSERT INTO variant_inventory(tenant,variant_id,inventory_item_id,required_quantity)
                    SELECT t,vid,handle,1 FROM variants v WHERE v.tenant = t AND v.id = vid
                    ON CONFLICT (tenant,variant_id,inventory_item_id) DO NOTHING;
            END IF;
        ELSE
            DELETE FROM variant_inventory WHERE tenant = t AND variant_id = vid;
        END IF;
    END IF;

    -- Every accepted patch is a change to the record, including one that only moved a price or a link:
    -- the read answers updated_at, so it is touched once here rather than only when a column changed.
    UPDATE variants SET updated_at = CURRENT_TIMESTAMP WHERE tenant = t AND product_id = prod AND id = vid;

    RETURN 'ok';
EXCEPTION
    WHEN unique_violation OR foreign_key_violation OR lock_not_available THEN RETURN 'conflict';
    WHEN check_violation OR null_value_not_allowed OR invalid_text_representation THEN RETURN 'invalid';
END $$;

-- Cart lines point at a variant without cascading, so a variant in an open cart is refused rather
-- than taken out from under the line that prices it.
CREATE FUNCTION market.variant_drop(t text, prod text, vid text) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog, market AS $$
BEGIN
    PERFORM 1 FROM products WHERE tenant = t AND id = prod FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    DELETE FROM variants WHERE tenant = t AND product_id = prod AND id = vid;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    RETURN 'ok';
EXCEPTION
    WHEN foreign_key_violation OR lock_not_available THEN RETURN 'conflict';
END $$;
