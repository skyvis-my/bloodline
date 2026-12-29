SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.pricelists l
    WHERE l.price_type IS DISTINCT FROM 'sale' OR l.currency <> 'usd'
       OR (l.eligible_groups IS NOT NULL AND (cardinality(l.eligible_groups)=0 OR
           EXISTS (SELECT FROM unnest(l.eligible_groups) AS g(id) WHERE NOT EXISTS (
               SELECT FROM market.groups s WHERE s.tenant=l.tenant AND s.id=g.id))))
) AND NOT EXISTS (
    SELECT FROM market.quantity_prices p
    WHERE p.list_id IS NULL OR p.region_id IS NOT NULL OR p.minimum > 999999999
       OR p.maximum > 999999999
       OR EXISTS (
           SELECT FROM market.quantity_prices other
           WHERE other.tenant=p.tenant AND other.variant_id=p.variant_id AND other.list_id=p.list_id
             AND other.minimum > p.minimum AND (p.maximum IS NULL OR other.minimum<=p.maximum))
), 'Unsupported price list, group audience, overlapping, standalone or regional quantity price');

CREATE TEMP TABLE list_map ON COMMIT DROP AS
SELECT tenant,id,shop.pid(tenant,'price_list_' || id) AS target_id FROM market.pricelists;
ALTER TABLE list_map ADD PRIMARY KEY (tenant,id), ADD UNIQUE (target_id);

INSERT INTO public.price_list (id,title,description,status,starts_at,ends_at,rules_count,
    created_at,updated_at,metadata)
SELECT m.target_id,l.name,l.description,CASE l.status WHEN 'active' THEN 'active' ELSE 'draft' END,
    l.starts_at,l.ends_at,CASE WHEN l.eligible_groups IS NULL THEN 0 ELSE 1 END,
    l.created_at,coalesce(l.updated_at,l.created_at),
    jsonb_build_object('tenant',l.tenant,'external_id',l.id,'document',l.metadata)
FROM market.pricelists l JOIN list_map m USING (tenant,id);

INSERT INTO public.price_list_rule (id,price_list_id,attribute,value)
SELECT 'mgplr_' || m.target_id,m.target_id,'customer.groups.id',to_jsonb(l.eligible_groups)
FROM market.pricelists l JOIN list_map m USING (tenant,id)
WHERE l.eligible_groups IS NOT NULL;

INSERT INTO public.price (id,title,price_set_id,currency_code,amount,raw_amount,price_list_id,
    min_quantity,max_quantity,raw_min_quantity,raw_max_quantity)
SELECT 'price_mgtier_' || md5(jsonb_build_array(p.tenant,p.list_id,p.variant_id,p.minimum)::text),
    p.variant_id,'pset_' || v.target_id,'usd',p.amount / 100.0,shop.raw(p.amount / 100.0),
    l.target_id,p.minimum,p.maximum,shop.raw(p.minimum),shop.raw(p.maximum)
FROM market.quantity_prices p
JOIN list_map l ON l.tenant=p.tenant AND l.id=p.list_id
JOIN variant_map v ON v.tenant=p.tenant AND v.id=p.variant_id;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.price_rules r
    WHERE r.id COLLATE "C" !~ '^[A-Za-z0-9_-]{1,32}$'
       OR r.tenant COLLATE "C" !~ '^[A-Za-z0-9._@~-]{1,96}$'
       OR r.minimum > 100000000 OR r.cap > 100000000
       OR r.buy_product IS NOT NULL OR r.gift_product IS NOT NULL OR r.application_method IS NOT NULL
       OR r.promotion_code IS NOT NULL OR r.promotion_type IS NOT NULL OR r.promotion_status IS NOT NULL
       OR r.is_automatic IS NOT NULL OR r.is_tax_inclusive IS NOT NULL
       OR r.promotion_limit IS NOT NULL OR r.promotion_used <> 0 OR r.promotion_method IS NOT NULL
       OR r.promotion_rules_doc IS NOT NULL OR r.promotion_metadata IS NOT NULL
), 'Unsupported legacy coupon or promotion configuration');

CREATE TEMP TABLE coupon_map ON COMMIT DROP AS
SELECT tenant,id,shop.pid(tenant,id) AS target_id FROM market.price_rules;
ALTER TABLE coupon_map ADD PRIMARY KEY (tenant,id), ADD UNIQUE (target_id);

DO $$
DECLARE
    rule record;
BEGIN
    FOR rule IN SELECT r.*,m.target_id FROM market.price_rules r JOIN coupon_map m USING (tenant,id)
                ORDER BY tenant,id LOOP
        PERFORM shop.api_pricerules_create(rule.tenant,'legacy-import','','','',jsonb_build_object(
            'id',rule.id,'rate_bps',rule.rate_bps,'minimum',rule.minimum,'cap',rule.cap,'active',rule.active));
        UPDATE public.promotion
        SET created_at=rule.created_at,updated_at=rule.updated_at WHERE id=rule.target_id;
        UPDATE public.promotion_application_method
        SET created_at=rule.created_at,updated_at=rule.updated_at WHERE promotion_id=rule.target_id;
    END LOOP;
END $$;
