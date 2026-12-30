ALTER TABLE market.variants ADD COLUMN allow_backorder boolean NOT NULL DEFAULT false;
ALTER TABLE market.products
    ADD COLUMN publication text NOT NULL DEFAULT 'published'
        CHECK (publication IN ('draft','published','proposed','rejected')),
    ADD COLUMN channel_scoped boolean NOT NULL DEFAULT false;
CREATE TABLE market.store_channels (
    tenant text NOT NULL,
    channel_id text NOT NULL,
    PRIMARY KEY(tenant,channel_id),
    FOREIGN KEY(tenant,channel_id) REFERENCES market.channels(tenant,id) ON DELETE CASCADE
);
UPDATE market.products p SET channel_scoped=true WHERE EXISTS (
    SELECT FROM market.channel_products c WHERE c.tenant=p.tenant AND c.product_id=p.id);
CREATE FUNCTION market.scope_product() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    UPDATE market.products SET channel_scoped=true
    WHERE tenant=NEW.tenant AND id=NEW.product_id AND NOT channel_scoped;
    RETURN NEW;
END $$;
CREATE TRIGGER scope_product AFTER INSERT OR UPDATE OF tenant,product_id ON market.channel_products
    FOR EACH ROW EXECUTE FUNCTION market.scope_product();

CREATE FUNCTION market.store_key() RETURNS text LANGUAGE sql STABLE AS $$
    SELECT nullif(current_setting('market.selector',true),'')
$$;
CREATE FUNCTION market.channel_filter() RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT coalesce(nullif(current_setting('market.channels',true),'')::jsonb,'[]')
$$;
CREATE VIEW market.effective_channels AS
SELECT tenant,channel_id FROM (
    SELECT tenant,channel_id FROM market.store_channels WHERE market.store_key() IS NULL
    UNION ALL
    SELECT a.tenant,a.channel_id FROM market.api_key_channels a
    JOIN market.api_keys k ON k.tenant=a.tenant AND k.id=a.key_id
    WHERE a.key_id=market.store_key() AND (k.revoked_at IS NULL OR k.revoked_at>CURRENT_TIMESTAMP)
) members WHERE market.channel_filter()='[]' OR market.channel_filter() ? channel_id;

CREATE VIEW market.store_products AS
SELECT p.* FROM market.products p
WHERE p.publication='published' AND ((NOT p.channel_scoped AND market.store_key() IS NULL AND market.channel_filter()='[]') OR EXISTS (
    SELECT FROM market.channel_products c
    JOIN market.effective_channels s USING (tenant,channel_id)
    WHERE c.tenant=p.tenant AND c.product_id=p.id
));

CREATE FUNCTION market.linked_products(t text, group_id text, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(
        (CASE WHEN '*products'=ANY(fields) OR 'products.id'=ANY(fields)
              THEN jsonb_build_object('id',p.id) ELSE '{}'::jsonb END) ||
        (CASE WHEN '*products'=ANY(fields) OR 'products.title'=ANY(fields)
              THEN jsonb_build_object('title',p.title) ELSE '{}'::jsonb END) ||
        (CASE WHEN 'products.variants.sku'=ANY(fields) THEN jsonb_build_object('variants',
            COALESCE((SELECT jsonb_agg(jsonb_build_object('sku',v.sku) ORDER BY v.id)
                      FROM market.variants v WHERE v.tenant=p.tenant AND v.product_id=p.id),'[]'::jsonb))
            ELSE '{}'::jsonb END) ORDER BY p.id),'[]'::jsonb)
    FROM market.catalog_links l JOIN market.store_products p ON p.tenant=l.tenant AND p.id=l.product_id
    WHERE l.tenant=t AND l.taxonomy_id=group_id
$$;

CREATE FUNCTION market.store_fields(t text, doc jsonb, selection text) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
    fields text[] := string_to_array(selection,',');
    result jsonb;
BEGIN
    IF selection='' THEN RETURN doc; END IF;
    SELECT COALESCE(jsonb_object_agg(key,value),'{}'::jsonb) INTO result
    FROM jsonb_each(doc) WHERE key=ANY(fields) OR '*products'=ANY(fields);
    IF fields && ARRAY['*products','products.id','products.title','products.variants.sku'] THEN
        result := result || jsonb_build_object('products',market.linked_products(t,doc->>'id',fields));
    END IF;
    IF 'category_children.products.title'=ANY(fields) OR 'category_children.id'=ANY(fields) THEN
        result := result || jsonb_build_object('category_children',COALESCE((
            SELECT jsonb_agg(market.store_fields(t,child,
                CASE WHEN 'category_children.products.title'=ANY(fields) THEN 'id,products.title' ELSE 'id' END)
                ORDER BY ord) FROM jsonb_array_elements(doc->'category_children') WITH ORDINALITY AS c(child,ord)
        ),'[]'::jsonb));
    END IF;
    RETURN result;
END $$;

CREATE VIEW market.store_taxonomy AS
SELECT t.tenant,t.id,t.kind,
    jsonb_build_object('id',t.id,'name',t.name,'created_at',t.created_at,'updated_at',t.updated_at,
        'external_id',t.external_id,'metadata',NULL) ||
    CASE WHEN t.kind='collection' THEN jsonb_build_object('title',t.name,'handle',t.handle)
         ELSE jsonb_build_object('value',t.name) END AS document
FROM market.taxonomy t WHERE t.kind<>'category' AND t.is_active AND NOT t.is_internal
UNION ALL
SELECT tenant,id,'category',document FROM market.store_categories;

CREATE FUNCTION market.publish_variant(t text, data jsonb) RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,market AS $$
DECLARE
    pid text := 'prod_'||replace(gen_random_uuid()::text,'-','');
    vid text;
    variant jsonb;
    opt jsonb;
    price jsonb;
    inventory boolean;
    variants jsonb := '[]';
    choices jsonb := '{}';
    combinations jsonb := '[]';
    channels jsonb := COALESCE(data->'sales_channels','[]'::jsonb);
    tags jsonb := COALESCE(data->'tags','[]'::jsonb);
    ref jsonb;
    amount numeric;
BEGIN
    IF NOT data ? 'variants' THEN
        IF (data - ARRAY['title','options','shipping_profile_id','categories','status']='{}'
            AND coalesce(data->>'status','draft')='draft'
            AND jsonb_typeof(data->'shipping_profile_id')='string'
            AND jsonb_typeof(coalesce(data->'categories','[]'))='array'
            AND jsonb_array_length(coalesce(data->'categories','[]'))<=64) IS NOT TRUE THEN
            RETURN 'invalid';
        END IF;
        data := data || '{"status":"draft"}'::jsonb;
    END IF;
    IF (jsonb_typeof(data)='object'
        AND (NOT data ? 'variants' OR data - ARRAY['title','status','variants','options','sales_channels','tags','type_id']='{}')
        AND jsonb_typeof(data->'title')='string' AND octet_length(btrim(data->>'title')) BETWEEN 1 AND 512
        AND data->>'status' IN ('draft','published','proposed','rejected')
        AND (NOT data ? 'variants' OR jsonb_array_length(data->'variants') BETWEEN 1 AND 64)
        AND jsonb_array_length(data->'options') BETWEEN 1 AND 16
        AND jsonb_array_length(channels)<=64 AND jsonb_array_length(tags)<=64
        AND (NOT data ? 'type_id' OR jsonb_typeof(data->'type_id')='string')) IS NOT TRUE THEN
        RETURN 'invalid';
    END IF;
    FOR opt IN SELECT value FROM jsonb_array_elements(data->'options') LOOP
        IF (jsonb_typeof(opt)='object' AND opt - ARRAY['title','values']='{}'
            AND jsonb_typeof(opt->'title')='string' AND length(btrim(opt->>'title')) BETWEEN 1 AND 128
            AND NOT choices ? (opt->>'title') AND jsonb_array_length(opt->'values') BETWEEN 1 AND 64
            AND NOT EXISTS (SELECT FROM jsonb_array_elements(opt->'values') x
                WHERE jsonb_typeof(x)<>'string' OR length(btrim(x#>>'{}')) NOT BETWEEN 1 AND 128)
            AND (SELECT count(DISTINCT x) FROM jsonb_array_elements(opt->'values') x)=jsonb_array_length(opt->'values'))
            IS NOT TRUE THEN RETURN 'invalid'; END IF;
        choices := choices || jsonb_build_object(opt->>'title',opt->'values');
    END LOOP;
    IF NOT data ? 'variants' THEN
        PERFORM 1 FROM market.shipping_profiles WHERE tenant=t AND id=data->>'shipping_profile_id'
            AND deleted_at IS NULL FOR SHARE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        INSERT INTO market.products(tenant,id,title,unit_price,stock,publication,channel_scoped,manage_inventory,
                                    shipping_profile_id,draft_options)
            VALUES(t,pid,data->>'title',0,0,'draft',true,true,data->>'shipping_profile_id',data->'options');
        FOR ref IN SELECT value FROM jsonb_array_elements(data->'categories') ORDER BY value->>'id' LOOP
            IF (jsonb_typeof(ref->'id')='string' AND ref-'id'='{}') IS NOT TRUE THEN RETURN 'invalid'; END IF;
            INSERT INTO market.catalog_links(tenant,product_id,kind,taxonomy_id)
                SELECT t,pid,'category',id FROM market.taxonomy
                WHERE tenant=t AND kind='category' AND id=ref->>'id' ON CONFLICT DO NOTHING;
            IF NOT FOUND THEN RETURN 'invalid'; END IF;
        END LOOP;
        RETURN jsonb_build_object('product',data || jsonb_build_object('id',pid,'variants',variants))::text;
    END IF;
    FOR variant IN SELECT value FROM jsonb_array_elements(data->'variants') LOOP
        SELECT x INTO price FROM jsonb_array_elements(variant->'prices') x
        WHERE NOT x ? 'rules' AND coalesce(x->>'min_quantity','1')='1' LIMIT 1;
        IF (jsonb_typeof(variant)='object' AND variant - ARRAY['title','sku','options','prices','manage_inventory','inventory_items','allow_backorder']='{}'
            AND (NOT variant ? 'allow_backorder' OR jsonb_typeof(variant->'allow_backorder')='boolean')
            AND (NOT variant ? 'manage_inventory' OR jsonb_typeof(variant->'manage_inventory')='boolean')
            AND jsonb_typeof(variant->'title')='string' AND length(btrim(variant->>'title')) BETWEEN 1 AND 512
            AND (NOT variant ? 'sku' OR (jsonb_typeof(variant->'sku')='string' AND length(btrim(variant->>'sku')) BETWEEN 1 AND 128))
            AND jsonb_typeof(variant->'options')='object'
            AND (SELECT count(*) FROM jsonb_object_keys(variant->'options'))=jsonb_array_length(data->'options')
            AND NOT EXISTS (SELECT FROM jsonb_each(variant->'options') v
                WHERE jsonb_typeof(v.value)<>'string' OR (choices->v.key ? (v.value#>>'{}')) IS NOT TRUE)
            AND NOT EXISTS (SELECT FROM jsonb_array_elements(combinations) x WHERE x=variant->'options')
            AND jsonb_array_length(variant->'prices') BETWEEN 1 AND 64
            AND price->>'currency_code'='usd' AND jsonb_typeof(price->'amount')='number') IS NOT TRUE
            THEN RETURN 'invalid'; END IF;
        amount := (price->>'amount')::numeric * 100;
        IF amount<>trunc(amount) OR amount NOT BETWEEN 0 AND 100000000 THEN RETURN 'invalid'; END IF;
        IF inventory IS NULL THEN
            inventory := COALESCE((variant->>'manage_inventory')::boolean,true);
            INSERT INTO market.products(tenant,id,title,unit_price,stock,publication,channel_scoped,manage_inventory)
                VALUES(t,pid,data->>'title',amount,0,data->>'status',true,inventory);
        ELSIF inventory<>COALESCE((variant->>'manage_inventory')::boolean,true) THEN
            RETURN 'invalid';
        END IF;
        vid := 'variant_'||replace(gen_random_uuid()::text,'-','');
        INSERT INTO market.variants(tenant,id,product_id,sku,title,unit_price,options,allow_backorder)
            VALUES(t,vid,pid,COALESCE(variant->>'sku',vid),variant->>'title',amount,variant->'options',COALESCE((variant->>'allow_backorder')::boolean,false));
        IF jsonb_array_length(variant->'prices')>1 OR price ?| ARRAY['min_quantity','max_quantity'] THEN
            FOR price IN SELECT value FROM jsonb_array_elements(variant->'prices') LOOP
                IF NOT market.put_tier(t,vid,NULL,price) THEN RETURN 'invalid'; END IF;
            END LOOP;
        ELSIF price-ARRAY['currency_code','amount']<>'{}' THEN RETURN 'invalid';
        END IF;
        IF variant ? 'inventory_items' THEN
            IF NOT inventory OR jsonb_array_length(variant->'inventory_items') NOT BETWEEN 1 AND 64 THEN
                RETURN 'invalid';
            END IF;
            FOR ref IN SELECT value FROM jsonb_array_elements(variant->'inventory_items') LOOP
                IF (jsonb_typeof(ref)='object' AND ref-ARRAY['inventory_item_id','required_quantity']='{}'
                    AND jsonb_typeof(ref->'inventory_item_id')='string'
                    AND jsonb_typeof(ref->'required_quantity')='number'
                    AND (ref->>'required_quantity')::numeric>0) IS NOT TRUE
                    THEN RETURN 'invalid'; END IF;
                INSERT INTO market.variant_inventory(tenant,variant_id,inventory_item_id,required_quantity)
                    VALUES(t,vid,ref->>'inventory_item_id',(ref->>'required_quantity')::numeric);
            END LOOP;
        END IF;
        combinations := combinations || jsonb_build_array(variant->'options');
        variants := variants || jsonb_build_array(variant || jsonb_build_object('id',vid));
    END LOOP;
    FOR ref IN SELECT value FROM jsonb_array_elements(channels) LOOP
        IF ref<>jsonb_build_object('id',ref->>'id') OR ref->>'id' IS NULL THEN RETURN 'invalid'; END IF;
        INSERT INTO market.channel_products(tenant,channel_id,product_id) VALUES(t,ref->>'id',pid);
    END LOOP;
    FOR ref IN SELECT value FROM jsonb_array_elements(tags) LOOP
        IF ref<>jsonb_build_object('id',ref->>'id') OR ref->>'id' IS NULL THEN RETURN 'invalid'; END IF;
        INSERT INTO market.catalog_links(tenant,product_id,kind,taxonomy_id)
            SELECT t,pid,'tag',id FROM market.taxonomy WHERE tenant=t AND kind='tag' AND id=ref->>'id';
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END LOOP;
    IF data ? 'type_id' THEN
        INSERT INTO market.catalog_links(tenant,product_id,kind,taxonomy_id)
            SELECT t,pid,'type',id FROM market.taxonomy WHERE tenant=t AND kind='type' AND id=data->>'type_id';
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END IF;
    RETURN jsonb_build_object('product',jsonb_build_object('id',pid,'title',data->>'title',
        'status',data->>'status','variants',variants))::text;
EXCEPTION
    WHEN unique_violation THEN RETURN 'conflict';
    WHEN foreign_key_violation THEN RETURN 'missing';
    WHEN data_exception OR check_violation THEN RETURN 'invalid';
END $$;
