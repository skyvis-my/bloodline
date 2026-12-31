SET search_path = market, pg_catalog;

-- The Medusa product document carries members the compact catalog had no home for: a description, a
-- handle, a discount policy on the product, and the codes a variant is scanned by. Each one gets a real
-- column here, and the gallery and the catalog memberships land in the tables that already hold them for
-- the single-item writes (product_images, catalog_links). Nothing is admitted that this file cannot store,
-- so what the create answers is what the product, variant and storefront reads find afterwards.
--
-- The description stays separate from `market.inventory_items.description` on purpose. An item row is the
-- claim that the item routes filed that product (`admin/inventory/inventory.blood` joins it to build the
-- inventory list), so a create that only describes a product must not raise one. Both columns are read
-- with the item value winning, which is the value a later patch sets; the product read and the translation
-- source resolve the pair the same way.
ALTER TABLE market.products ADD COLUMN description text;
ALTER TABLE market.products ADD COLUMN handle text;
ALTER TABLE market.products ADD COLUMN discountable boolean NOT NULL DEFAULT true;

-- The description is the width the inventory-item patch already accepts, and a handle is a slug: lowercase,
-- one segment, bounded by the same width as a variant sku. Uniqueness is deliberately not claimed for a
-- handle: no compact read resolves a product by one, so a second document carrying the same slug stays a
-- stored label rather than a conflict no answer could show.
ALTER TABLE market.products ADD CONSTRAINT product_description_shape CHECK (
    description IS NULL OR octet_length(description) <= 4096);
ALTER TABLE market.products ADD CONSTRAINT product_handle_shape CHECK (
    handle IS NULL OR handle ~ '^[a-z0-9][a-z0-9_-]{0,127}$');

ALTER TABLE market.variants ADD COLUMN barcode text;
ALTER TABLE market.variants ADD COLUMN ean text;
ALTER TABLE market.variants ADD COLUMN upc text;
ALTER TABLE market.variants ADD CONSTRAINT variant_code_shape CHECK (
    coalesce(octet_length(barcode),0) <= 128
    AND coalesce(octet_length(ean),0) <= 128
    AND coalesce(octet_length(upc),0) <= 128);

-- The variant document every Admin variant endpoint renders, rewritten with nothing changed but the three
-- codes added beside the sku. A variant keeps its own shipping answer because one that starts being tracked
-- needs it, and tracking is still answered by the links rather than a flag.
CREATE OR REPLACE FUNCTION market.variant_document(v market.variants) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, market AS $$
    SELECT jsonb_build_object(
        'id', v.id,
        'product_id', v.product_id,
        'title', v.title,
        'sku', v.sku,
        'barcode', v.barcode,
        'ean', v.ean,
        'upc', v.upc,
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

-- The Admin create now takes the whole document these fixtures send. Every member is checked for kind and
-- width before anything is written, then lands in a column of its own or in the link row that already
-- carries it for the single-item writes, and the answer is read back off those rows rather than handed
-- straight off the body: a member the create reports is a member the product, variant and storefront reads
-- reproduce. A body that names anything outside this set is refused whole, so a mistyped member cannot be
-- mistaken for a stored one. A product with no variants stays what it was: a draft that needs the shipping
-- profile it ships under, because the compact row records one and has no price to derive from.
CREATE OR REPLACE FUNCTION market.publish_variant(t text, data jsonb) RETURNS text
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
    options jsonb := COALESCE(data->'options','[]'::jsonb);
    channels jsonb := COALESCE(data->'sales_channels','[]'::jsonb);
    tags jsonb := COALESCE(data->'tags','[]'::jsonb);
    categories jsonb := COALESCE(data->'categories','[]'::jsonb);
    images jsonb := COALESCE(data->'images','[]'::jsonb);
    pub text := coalesce(data->>'status','draft');
    image_ids text[] := '{}';
    image_id text;
    stored jsonb;
    kept jsonb;
    named text;
    ref jsonb;
    amount numeric;
    cents bigint;
BEGIN
    IF (jsonb_typeof(data)='object'
        AND data - ARRAY['title','status','variants','options','sales_channels','tags','type_id',
                         'shipping_profile_id','description','handle','images','categories',
                         'collection_id','metadata','discountable']='{}'
        AND pub IN ('draft','published','proposed','rejected')
        AND jsonb_typeof(data->'title')='string' AND octet_length(btrim(data->>'title')) BETWEEN 1 AND 512
        AND (NOT data ? 'description' OR (jsonb_typeof(data->'description')='string'
            AND octet_length(data->>'description')<=4096))
        AND (NOT data ? 'handle' OR (jsonb_typeof(data->'handle')='string'
            AND data->>'handle' ~ '^[a-z0-9][a-z0-9_-]{0,127}$'))
        AND (NOT data ? 'discountable' OR jsonb_typeof(data->'discountable')='boolean')
        AND (NOT data ? 'metadata' OR jsonb_typeof(data->'metadata')='object')
        AND (NOT data ? 'shipping_profile_id' OR jsonb_typeof(data->'shipping_profile_id')='string')
        AND (NOT data ? 'type_id' OR jsonb_typeof(data->'type_id')='string')
        AND (NOT data ? 'collection_id' OR jsonb_typeof(data->'collection_id')='string')
        AND jsonb_typeof(options)='array' AND jsonb_typeof(channels)='array'
        AND jsonb_typeof(tags)='array' AND jsonb_typeof(categories)='array'
        AND jsonb_typeof(images)='array'
        AND jsonb_array_length(channels)<=64 AND jsonb_array_length(tags)<=64
        AND jsonb_array_length(categories)<=64 AND jsonb_array_length(images)<=32
        AND (data ? 'variants'
            -- One option title per axis, and every variant carries a map over exactly those titles, so the
            -- option list is what makes a variant addressable inside its product.
            AND (jsonb_array_length(data->'variants') BETWEEN 1 AND 64
                AND jsonb_array_length(options) BETWEEN 1 AND 16)
            OR NOT (data ? 'variants')
                AND data ? 'shipping_profile_id' AND pub='draft'
                AND (NOT data ? 'options' OR jsonb_array_length(options) BETWEEN 1 AND 16))) IS NOT TRUE THEN
        RETURN 'invalid';
    END IF;
    FOR opt IN SELECT value FROM jsonb_array_elements(options) LOOP
        IF (jsonb_typeof(opt)='object' AND opt - ARRAY['title','values']='{}'
            AND jsonb_typeof(opt->'title')='string' AND length(btrim(opt->>'title')) BETWEEN 1 AND 128
            AND NOT choices ? (opt->>'title') AND jsonb_array_length(opt->'values') BETWEEN 1 AND 64
            AND NOT EXISTS (SELECT FROM jsonb_array_elements(opt->'values') x
                WHERE jsonb_typeof(x)<>'string' OR length(btrim(x#>>'{}')) NOT BETWEEN 1 AND 128)
            AND (SELECT count(DISTINCT x) FROM jsonb_array_elements(opt->'values') x)=jsonb_array_length(opt->'values'))
            IS NOT TRUE THEN RETURN 'invalid'; END IF;
        choices := choices || jsonb_build_object(opt->>'title',opt->'values');
    END LOOP;
    IF data ? 'shipping_profile_id' THEN
        PERFORM 1 FROM market.shipping_profiles WHERE tenant=t AND id=data->>'shipping_profile_id'
            AND deleted_at IS NULL FOR SHARE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END IF;
    IF NOT data ? 'variants' THEN
        INSERT INTO market.products(tenant,id,title,unit_price,stock,publication,channel_scoped,manage_inventory,
                                    shipping_profile_id,draft_options,description,handle,discountable,metadata)
            VALUES(t,pid,data->>'title',0,0,'draft',true,true,data->>'shipping_profile_id',
                   CASE WHEN data ? 'options' THEN options END,data->>'description',data->>'handle',
                   coalesce((data->>'discountable')::boolean,true),COALESCE(data->'metadata','{}'::jsonb));
    END IF;
    FOR variant IN SELECT value FROM jsonb_array_elements(CASE WHEN data ? 'variants'
            THEN data->'variants' ELSE '[]'::jsonb END) LOOP
        SELECT x INTO price FROM jsonb_array_elements(variant->'prices') x
        WHERE x->>'currency_code'='usd' AND NOT x ? 'rules'
            AND coalesce(x->>'min_quantity','1')='1' LIMIT 1;
        IF (jsonb_typeof(variant)='object'
            AND variant - ARRAY['title','sku','options','prices','manage_inventory','inventory_items',
                                'allow_backorder','barcode','ean','upc']='{}'
            AND (NOT variant ? 'allow_backorder' OR jsonb_typeof(variant->'allow_backorder')='boolean')
            AND (NOT variant ? 'manage_inventory' OR jsonb_typeof(variant->'manage_inventory')='boolean')
            AND (NOT variant ? 'barcode' OR (jsonb_typeof(variant->'barcode')='string'
                AND octet_length(variant->>'barcode') BETWEEN 1 AND 128))
            AND (NOT variant ? 'ean' OR (jsonb_typeof(variant->'ean')='string'
                AND octet_length(variant->>'ean') BETWEEN 1 AND 128))
            AND (NOT variant ? 'upc' OR (jsonb_typeof(variant->'upc')='string'
                AND octet_length(variant->>'upc') BETWEEN 1 AND 128))
            AND jsonb_typeof(variant->'title')='string' AND length(btrim(variant->>'title')) BETWEEN 1 AND 512
            AND (NOT variant ? 'sku' OR (jsonb_typeof(variant->'sku')='string' AND length(btrim(variant->>'sku')) BETWEEN 1 AND 128))
            AND jsonb_typeof(variant->'options')='object'
            AND (SELECT count(*) FROM jsonb_object_keys(variant->'options'))=jsonb_array_length(options)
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
            INSERT INTO market.products(tenant,id,title,unit_price,stock,publication,channel_scoped,manage_inventory,
                                        shipping_profile_id,draft_options,description,handle,discountable,metadata)
                VALUES(t,pid,data->>'title',amount,0,pub,true,inventory,
                       data->>'shipping_profile_id',options,
                       data->>'description',data->>'handle',
                       coalesce((data->>'discountable')::boolean,true),COALESCE(data->'metadata','{}'::jsonb));
        ELSIF inventory<>COALESCE((variant->>'manage_inventory')::boolean,true) THEN
            RETURN 'invalid';
        END IF;
        vid := 'variant_'||replace(gen_random_uuid()::text,'-','');
        INSERT INTO market.variants(tenant,id,product_id,sku,title,unit_price,options,allow_backorder,
                                    barcode,ean,upc)
            VALUES(t,vid,pid,COALESCE(variant->>'sku',vid),variant->>'title',amount,variant->'options',
                   COALESCE((variant->>'allow_backorder')::boolean,false),
                   variant->>'barcode',variant->>'ean',variant->>'upc');
        IF jsonb_array_length(variant->'prices')>1 OR price ?| ARRAY['min_quantity','max_quantity'] THEN
            -- usd is the price the compact row sells from, so its tiers stay in quantity_prices. The other
            -- currencies of the same document have a table of their own, and a variant_prices row is read
            -- back in the units it was written in, exactly as the variant patch path stores it.
            FOR price IN SELECT value FROM jsonb_array_elements(variant->'prices') LOOP
                IF price->>'currency_code'='usd' THEN
                    IF NOT market.put_tier(t,vid,NULL,price) THEN RETURN 'invalid'; END IF;
                ELSIF (jsonb_typeof(price)='object'
                    AND price-ARRAY['currency_code','amount']='{}'
                    AND (price->>'currency_code') COLLATE "C" ~ '^[a-z]{3}\Z'
                    AND jsonb_typeof(price->'amount')='number') IS NOT TRUE THEN
                    RETURN 'invalid';
                ELSE
                    cents := (price->>'amount')::numeric::bigint;
                    IF cents::numeric<>(price->>'amount')::numeric
                        OR cents NOT BETWEEN 0 AND 100000000 THEN RETURN 'invalid'; END IF;
                    INSERT INTO market.variant_prices(tenant,variant_id,currency_code,amount)
                        VALUES(t,vid,price->>'currency_code',cents)
                        ON CONFLICT (tenant,variant_id,currency_code) DO UPDATE SET amount = EXCLUDED.amount;
                END IF;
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
    FOR ref IN SELECT value FROM jsonb_array_elements(images) LOOP
        IF (jsonb_typeof(ref)='object' AND ref-ARRAY['id','url']='{}'
            AND jsonb_typeof(ref->'url')='string' AND btrim(ref->>'url')<>''
            AND octet_length(ref->>'url')<=2048
            AND (NOT ref ? 'id' OR jsonb_typeof(ref->'id')='string')) IS NOT TRUE THEN RETURN 'invalid'; END IF;
        image_id := coalesce(ref->>'id','img_'||gen_random_uuid()::text);
        IF image_id !~ '^[a-zA-Z0-9_-]{1,80}$' OR image_id=ANY(image_ids) THEN RETURN 'invalid'; END IF;
        image_ids := image_ids || image_id;
        INSERT INTO market.product_images(tenant,product_id,id,url) VALUES(t,pid,image_id,ref->>'url');
    END LOOP;
    FOR ref IN SELECT value FROM jsonb_array_elements(categories) ORDER BY value->>'id' LOOP
        IF (jsonb_typeof(ref->'id')='string' AND ref-'id'='{}') IS NOT TRUE THEN RETURN 'invalid'; END IF;
        INSERT INTO market.catalog_links(tenant,product_id,kind,taxonomy_id)
            SELECT t,pid,'category',id FROM market.taxonomy
            WHERE tenant=t AND kind='category' AND id=ref->>'id' ON CONFLICT DO NOTHING;
        IF NOT FOUND THEN RETURN 'invalid'; END IF;
    END LOOP;
    IF data ? 'collection_id' THEN
        INSERT INTO market.catalog_links(tenant,product_id,kind,taxonomy_id)
            SELECT t,pid,'collection',id FROM market.taxonomy
            WHERE tenant=t AND kind='collection' AND id=data->>'collection_id';
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END IF;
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
    SELECT jsonb_strip_nulls(jsonb_build_object(
        'title',p.title,'status',p.publication,'options',p.draft_options,
        'description',p.description,'handle',p.handle,'discountable',p.discountable,
        'metadata',p.metadata,'shipping_profile_id',p.shipping_profile_id,
        'collection_id',(SELECT l.taxonomy_id FROM market.catalog_links l
            WHERE l.tenant=p.tenant AND l.product_id=p.id AND l.kind='collection'),
        'type_id',(SELECT l.taxonomy_id FROM market.catalog_links l
            WHERE l.tenant=p.tenant AND l.product_id=p.id AND l.kind='type'),
        'categories',(SELECT NULLIF(jsonb_agg(jsonb_build_object('id',l.taxonomy_id) ORDER BY l.taxonomy_id),'[]'::jsonb)
            FROM market.catalog_links l WHERE l.tenant=p.tenant AND l.product_id=p.id AND l.kind='category'),
        'tags',(SELECT NULLIF(jsonb_agg(jsonb_build_object('id',l.taxonomy_id) ORDER BY l.taxonomy_id),'[]'::jsonb)
            FROM market.catalog_links l WHERE l.tenant=p.tenant AND l.product_id=p.id AND l.kind='tag'),
        'sales_channels',(SELECT NULLIF(jsonb_agg(jsonb_build_object('id',c.channel_id) ORDER BY c.channel_id),'[]'::jsonb)
            FROM market.channel_products c WHERE c.tenant=p.tenant AND c.product_id=p.id),
        'images',(SELECT NULLIF(jsonb_agg(jsonb_build_object('id',i.id,'url',i.url) ORDER BY i.id),'[]'::jsonb)
            FROM market.product_images i WHERE i.tenant=p.tenant AND i.product_id=p.id)
        )) || jsonb_build_object('variants',variants) INTO stored
        FROM market.products p WHERE p.tenant=t AND p.id=pid;
    -- The caller is answered in the members it named, plus the identity and the publication the server
    -- chose for itself, with every value taken from the row the write made.
    kept := jsonb_build_object('id',pid,'title',stored->'title','status',stored->'status',
        'variants',stored->'variants');
    FOR named IN SELECT key FROM jsonb_each(data) LOOP
        IF stored ? named THEN kept := kept || jsonb_build_object(named,stored->named); END IF;
    END LOOP;
    RETURN jsonb_build_object('product',kept)::text;
EXCEPTION
    WHEN unique_violation THEN RETURN 'conflict';
    WHEN foreign_key_violation THEN RETURN 'missing';
    WHEN data_exception OR check_violation THEN RETURN 'invalid';
END $$;
