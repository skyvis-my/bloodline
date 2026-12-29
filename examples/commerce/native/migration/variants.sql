SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.variants v
    WHERE v.id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR octet_length(v.sku) > 512 OR octet_length(v.title) > 512 OR v.unit_price > 100000000
       OR EXISTS (SELECT FROM jsonb_each(v.options) f
           WHERE f.key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
              OR jsonb_typeof(f.value) <> 'string'
              OR NOT shop.catalog_option_choice(f.value #>> '{}'))
) AND NOT EXISTS (
    SELECT FROM market.variants GROUP BY tenant,product_id,options HAVING count(*) > 1
), 'Unsupported configured variant identifier, price or option combination');

CREATE TEMP TABLE variant_map ON COMMIT DROP AS
SELECT v.tenant,v.id,v.product_id,p.target_id AS target_product,
    'variant_mg_' || md5(jsonb_build_array(v.tenant,v.id)::text) AS target_id
FROM market.variants v JOIN product_map p ON p.tenant=v.tenant AND p.id=v.product_id;
ALTER TABLE variant_map ADD PRIMARY KEY (tenant,id), ADD UNIQUE (target_id);

-- Legacy variants without component links do not consume product counter stock.
-- The default product line continues to use the independent product counter.
INSERT INTO public.product_variant (id,product_id,title,sku,allow_backorder,manage_inventory,
    metadata,created_at,updated_at)
SELECT m.target_id,m.target_product,v.title,'admin:' || length(v.tenant) || ':' || v.tenant || ':' || v.sku,
    v.allow_backorder,false,jsonb_build_object('external_id',v.id,'sku',v.sku,'options',v.options),
    v.created_at,v.updated_at
FROM market.variants v JOIN variant_map m USING (tenant,id);

INSERT INTO public.price_set (id) SELECT 'pset_' || target_id FROM variant_map;
INSERT INTO public.product_variant_price_set (id,variant_id,price_set_id)
SELECT 'pvps_' || target_id,target_id,'pset_' || target_id FROM variant_map;

INSERT INTO public.price (id,price_set_id,currency_code,amount,raw_amount)
SELECT 'price_' || m.target_id,'pset_' || m.target_id,'usd',v.unit_price / 100.0,shop.raw(v.unit_price / 100.0)
FROM market.variants v JOIN variant_map m USING (tenant,id);

INSERT INTO public.price (id,price_set_id,currency_code,amount,raw_amount)
SELECT 'price_vbatch_' || m.target_id || '_' || p.currency_code,'pset_' || m.target_id,
    p.currency_code,p.amount / 100.0,shop.raw(p.amount / 100.0)
FROM market.variant_prices p JOIN variant_map m ON m.tenant=p.tenant AND m.id=p.variant_id;
