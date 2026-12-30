ALTER TABLE market.products ADD COLUMN manage_inventory boolean NOT NULL DEFAULT true;
CREATE FUNCTION market.default_cart_channel(t text) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT min(channel_id) FROM market.effective_channels
    WHERE tenant=t AND market.store_key() IS NOT NULL HAVING count(*)=1
$$;
ALTER TABLE market.carts ADD COLUMN sales_channel_id text,
    ADD COLUMN store_key text DEFAULT market.store_key(),
    ADD COLUMN price_snapshot jsonb,
    ADD FOREIGN KEY(tenant,sales_channel_id) REFERENCES market.channels(tenant,id);
ALTER TABLE market.variants ADD UNIQUE(tenant,product_id,id);
ALTER TABLE market.lines
    ADD COLUMN id text NOT NULL DEFAULT 'item_'||replace(gen_random_uuid()::text,'-',''),
    DROP CONSTRAINT lines_pkey,
    ADD PRIMARY KEY(tenant,id),
    ADD COLUMN metadata jsonb NOT NULL DEFAULT '{}' CHECK (
        jsonb_typeof(metadata)='object' AND octet_length(metadata::text)<=1024),
    ADD UNIQUE NULLS NOT DISTINCT (tenant,cart_id,product_id,variant_id,metadata),
    ADD COLUMN variant_id text,
    ADD FOREIGN KEY(tenant,product_id,variant_id) REFERENCES market.variants(tenant,product_id,id);

ALTER TABLE market.price_rules
    ADD COLUMN buy_product text,
    ADD COLUMN gift_product text,
    ADD COLUMN application_method jsonb,
    ADD FOREIGN KEY(tenant,buy_product) REFERENCES market.products(tenant,id),
    ADD FOREIGN KEY(tenant,gift_product) REFERENCES market.products(tenant,id),
    ADD CHECK ((buy_product IS NULL AND gift_product IS NULL AND (application_method IS NULL OR application_method->>'type'='fixed'))
        OR (buy_product IS NOT NULL AND gift_product IS NOT NULL AND buy_product<>gift_product
            AND application_method IS NOT NULL));
CREATE INDEX active_gifts ON market.price_rules(tenant,gift_product) WHERE active AND gift_product IS NOT NULL;

CREATE VIEW market.line_prices AS
SELECT l.*,p.title,CASE WHEN v.id IS NULL THEN p.unit_price ELSE selected.amount END AS price,
    selected.compare_at,coalesce(selected.inclusive,false) AS inclusive
FROM market.lines l JOIN market.products p ON p.tenant=l.tenant AND p.id=l.product_id
JOIN market.carts c ON c.tenant=l.tenant AND c.id=l.cart_id
LEFT JOIN market.variants v ON v.tenant=l.tenant AND v.id=l.variant_id
LEFT JOIN LATERAL market.resolve_price(l.tenant,v.id,c.region_id,l.quantity,v.unit_price,c.customer_subject) selected ON v.id IS NOT NULL;

CREATE VIEW market.cart_priced_lines AS
SELECT l.*,CASE WHEN EXISTS (
        SELECT FROM market.price_rules r JOIN market.lines b
        ON b.tenant=r.tenant AND b.product_id=r.buy_product AND b.cart_id=l.cart_id
        WHERE r.tenant=l.tenant AND r.gift_product=l.product_id AND r.active
    ) AND l.id=(
        SELECT g.id FROM market.line_prices g WHERE g.tenant=l.tenant AND g.cart_id=l.cart_id
            AND g.product_id=l.product_id ORDER BY g.price,g.id LIMIT 1
    ) THEN l.price ELSE 0 END AS saving
FROM market.line_prices l;

CREATE FUNCTION market.current_prices(t text, cart text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_object_agg(id,jsonb_build_array(quantity,price,saving,inclusive))
    FROM market.cart_priced_lines WHERE tenant=t AND cart_id=cart
$$;

CREATE FUNCTION market.cart_eligible(t text, cart text, product text) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT FROM market.carts c JOIN market.store_products p ON p.tenant=c.tenant AND p.id=product
        WHERE c.tenant=t AND c.id=cart AND (c.sales_channel_id IS NULL OR EXISTS (
            SELECT FROM market.channel_products cp JOIN market.effective_channels sc USING(tenant,channel_id)
            WHERE cp.tenant=t AND cp.channel_id=c.sales_channel_id AND cp.product_id=product)))
$$;

CREATE OR REPLACE VIEW market.store_carts AS
SELECT c.tenant,c.subject,c.id,
    jsonb_build_object('id',c.id,'version',c.version,'completed',c.completed,
        'items',COALESCE(summary.items,'[]'::jsonb),'quote',c.quote,
        'total',COALESCE(summary.total,0)/100.0,
        'discount_total',COALESCE(summary.saving,0)/100.0) ||
    CASE WHEN c.sales_channel_id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('sales_channel_id',c.sales_channel_id) END ||
    CASE WHEN c.email IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('email',c.email) END ||
    CASE WHEN r.id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('region_id',r.id,'currency_code',r.currency,
        'region',jsonb_build_object('id',r.id,'name',r.name,'currency_code',r.currency,
            'created_at',r.created_at)) END AS document
FROM market.carts c LEFT JOIN market.regions r ON r.tenant=c.tenant AND r.id=c.region_id
CROSS JOIN LATERAL (
    SELECT jsonb_agg(jsonb_build_object('id',l.id,'product_id',l.product_id,'variant_id',l.variant_id,
        'compare_at_unit_price',l.compare_at/100.0,'is_tax_inclusive',l.inclusive,
        'metadata',l.metadata,'quantity',l.quantity,'title',l.title,'unit_price',l.price/100.0,'discount_total',l.saving/100.0,
        'total',(l.price*l.quantity-l.saving)/100.0) ORDER BY l.product_id,l.variant_id,l.id) AS items,
        sum(l.price*l.quantity-l.saving) AS total,sum(l.saving) AS saving
    FROM market.cart_priced_lines l WHERE l.tenant=c.tenant AND l.cart_id=c.id
) summary;

CREATE FUNCTION market.create_promotion(t text, data jsonb) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    code text := data->>'code';
    method jsonb := data->'application_method';
    buy text := method#>>'{buy_rules,0,values,0}';
    gift text := method#>>'{target_rules,0,values,0}';
BEGIN
    IF data->>'type'='standard' THEN
        IF (code ~ '^[A-Za-z0-9_-]{1,32}$' AND data=jsonb_build_object(
            'code',code,'type','standard','status','active','is_automatic',true,'rules','[]'::jsonb,
            'application_method',jsonb_build_object('type','fixed','target_type','items','allocation','each',
                'currency_code',method->>'currency_code','value',method->'value',
                'max_quantity',method->'max_quantity','target_rules','[]'::jsonb))
            AND method->>'currency_code' ~ '^[a-z]{3}$'
            AND jsonb_typeof(method->'value')='number' AND method->>'value' ~ '^[1-9][0-9]{0,7}$'
            AND jsonb_typeof(method->'max_quantity')='number' AND method->>'max_quantity' ~ '^[1-9][0-9]{0,7}$')
            IS NOT TRUE THEN RETURN 'invalid'; END IF;
        INSERT INTO market.price_rules(tenant,id,rate_bps,application_method) VALUES(t,code,0,method);
        RETURN jsonb_build_object('promotion',data||jsonb_build_object('id',code))::text;
    END IF;
    IF code IS NULL OR code !~ '^[A-Za-z0-9_-]{1,32}$' OR buy IS NULL OR gift IS NULL OR buy=gift
       OR data<>jsonb_build_object('code',code,'type','buyget','status','active','is_automatic',true,
           'application_method',jsonb_build_object('type','percentage','target_type','items','allocation','each',
           'value',100,'max_quantity',1,'apply_to_quantity',1,'buy_rules_min_quantity',1,
           'buy_rules',jsonb_build_array(jsonb_build_object('attribute','items.product.id','operator','eq','values',jsonb_build_array(buy))),
           'target_rules',jsonb_build_array(jsonb_build_object('attribute','items.product.id','operator','eq','values',jsonb_build_array(gift)))))
    THEN RETURN 'invalid'; END IF;
    INSERT INTO market.price_rules(tenant,id,rate_bps,buy_product,gift_product,application_method)
        VALUES(t,code,0,buy,gift,method);
    RETURN jsonb_build_object('promotion',data||jsonb_build_object('id',code))::text;
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
          WHEN foreign_key_violation THEN RETURN 'missing';
END $$;

CREATE FUNCTION market.valid_line_metadata(doc jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_typeof(doc)='object' AND octet_length(doc::text)<=1024
$$;

CREATE FUNCTION market.variant_cart(t text, buyer text, cart text, data jsonb) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    area text := data->>'region_id';
    channel text := coalesce(data->>'sales_channel_id',market.default_cart_channel(t));
    items jsonb := COALESCE(data->'items','[]');
    address jsonb := data->'shipping_address';
    added integer;
BEGIN
    IF (data-ARRAY['email','region_id','sales_channel_id','items','currency_code','shipping_address']='{}'
        AND (NOT data ? 'currency_code' OR data->>'currency_code'='usd')
        AND (address IS NULL OR (jsonb_typeof(address)='object' AND address->>'country_code' ~ '^[a-zA-Z]{2}$')) AND
        jsonb_typeof(data->'region_id')='string' AND channel IS NOT NULL AND (NOT data ? 'sales_channel_id' OR jsonb_typeof(data->'sales_channel_id')='string')
        AND jsonb_typeof(items)='array' AND jsonb_array_length(items)<=100) IS NOT TRUE
        THEN RETURN 'invalid'; END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(items) i WHERE
        (jsonb_typeof(i->'variant_id')='string' AND jsonb_typeof(i->'quantity')='number'
        AND (i->>'quantity') ~ '^[1-9][0-9]?$' AND i-ARRAY['variant_id','quantity','metadata']='{}'
        AND market.valid_line_metadata(COALESCE(i->'metadata','{}'))) IS NOT TRUE)
        THEN RETURN 'invalid'; END IF;
    INSERT INTO market.carts(tenant,subject,id,region_id,email,sales_channel_id,shipping_address)
        SELECT t,buyer,cart,area,data->>'email',channel,
            address||jsonb_build_object('country',lower(address->>'country_code')) FROM market.regions r
        JOIN market.effective_channels s ON s.tenant=r.tenant AND s.channel_id=channel
        WHERE r.tenant=t AND r.id=area AND r.currency='usd';
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    WITH requested AS (
        SELECT v.product_id,v.id,(i->>'quantity')::integer AS qty,COALESCE(i->'metadata','{}') AS meta
        FROM jsonb_array_elements(items) i
        JOIN market.variants v ON v.tenant=t AND v.id=i->>'variant_id'
        JOIN market.store_products p ON p.tenant=t AND p.id=v.product_id
        JOIN market.channel_products cp ON cp.tenant=t AND cp.channel_id=channel AND cp.product_id=p.id
    ), written AS (
        INSERT INTO market.lines(tenant,cart_id,product_id,quantity,variant_id,metadata)
        SELECT t,cart,product_id,sum(qty),id,meta FROM requested GROUP BY product_id,id,meta
        RETURNING id
    )
    SELECT count(*) INTO added FROM requested;
    IF added<>jsonb_array_length(items) THEN RETURN 'missing'; END IF;
    RETURN 'ok';
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
          WHEN data_exception OR check_violation THEN RETURN 'invalid';
END $$;
