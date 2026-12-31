CREATE FUNCTION shop.pricing_groups(t text, customer_key text)
RETURNS TABLE (id text, external_id text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT g.id, g.metadata->>'external_id'
    FROM public.customer c
    JOIN public.customer_group_customer membership ON membership.customer_id = c.id
        AND membership.deleted_at IS NULL
    JOIN public.customer_group g ON g.id = membership.customer_group_id
        AND g.deleted_at IS NULL AND g.metadata->>'tenant' = t
    WHERE c.id = customer_key AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
$$;

CREATE FUNCTION shop.price_choices(t text, set_id text, currency text, qty numeric, region text, audiences jsonb)
RETURNS TABLE (id text, amount numeric, list_id text, kind text, minimum numeric, maximum numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH tier AS (
        SELECT price.* FROM public.price price
        WHERE price.price_set_id = set_id AND price.currency_code = currency
          AND price.price_list_id IS NULL AND price.deleted_at IS NULL
          AND (price.min_quantity IS NOT NULL OR price.max_quantity IS NOT NULL OR price.rules_count > 0)
          AND coalesce(price.min_quantity,1) <= qty AND (price.max_quantity IS NULL OR price.max_quantity >= qty)
          AND NOT EXISTS (SELECT FROM public.price_rule r WHERE r.price_id = price.id AND r.deleted_at IS NULL
              AND (r.attribute = 'region_id' AND r.operator = 'eq' AND EXISTS (
                  SELECT FROM public.region a WHERE a.id=region AND a.deleted_at IS NULL
                    AND (a.metadata->>'tenant'=t OR (a.id='reg_us' AND a.metadata->>'tenant' IS NULL))
                    AND r.value IN (a.id,a.metadata->>'external_id'))) IS NOT TRUE)
        ORDER BY price.rules_count DESC NULLS LAST, price.min_quantity DESC NULLS LAST, price.id LIMIT 1
    )
    SELECT tier.id,tier.amount,NULL::text,NULL::text,tier.min_quantity,tier.max_quantity FROM tier
    UNION ALL
    SELECT candidate.id, CASE WHEN EXISTS (
            SELECT FROM public.product_variant_price_set link JOIN public.product_variant v ON v.id = link.variant_id
            WHERE link.price_set_id = set_id AND link.deleted_at IS NULL AND v.deleted_at IS NULL
              AND v.metadata->>'price_list_minor_units' = 'true'
        ) THEN candidate.amount / 100 ELSE candidate.amount END,
            coalesce(list.metadata->>'external_id',list.id),list.type::text,candidate.min_quantity,candidate.max_quantity
        FROM public.price candidate
        JOIN public.price_list list ON list.id = candidate.price_list_id
        WHERE candidate.price_set_id = set_id
          AND candidate.currency_code = currency AND candidate.deleted_at IS NULL
          AND list.metadata->>'tenant' = t AND list.deleted_at IS NULL AND list.status = 'active'
          AND list.type IN ('sale','override')
          AND (list.starts_at IS NULL OR list.starts_at <= statement_timestamp())
          AND (list.ends_at IS NULL OR list.ends_at > statement_timestamp())
          AND (candidate.min_quantity IS NULL OR candidate.min_quantity <= qty)
          AND (candidate.max_quantity IS NULL OR candidate.max_quantity >= qty)
          AND NOT EXISTS (
              SELECT FROM public.price_list_rule audience
              WHERE audience.price_list_id = list.id AND audience.deleted_at IS NULL
                AND (audience.attribute = 'customer.groups.id'
                     AND jsonb_typeof(audience.value) = 'array'
                     AND EXISTS (
                         SELECT FROM jsonb_array_elements_text(audiences) AS member(id)
                         WHERE audience.value ? member.id
                     )) IS NOT TRUE
          )
          -- Native regional rules accept the region's external or physical ID.
          AND NOT EXISTS (
              SELECT FROM public.price_rule rule
              WHERE rule.price_id = candidate.id AND rule.deleted_at IS NULL
                AND NOT (
                    rule.attribute = 'region_id' AND rule.operator = 'eq' AND EXISTS (
                        SELECT FROM public.region area WHERE area.id = region AND area.deleted_at IS NULL
                          AND (area.metadata->>'tenant' = t OR
                               (area.id = 'reg_us' AND area.metadata->>'tenant' IS NULL))
                          AND rule.value IN (area.id, area.metadata->>'external_id')
                    )
                )
          )
$$;

CREATE FUNCTION shop.pricing_unit(t text, set_id text, base numeric, currency text,
                                  qty numeric, region text, audiences jsonb)
RETURNS numeric
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH choices AS (SELECT * FROM shop.price_choices(t,set_id,currency,qty,region,audiences))
    SELECT least(coalesce(min(amount) FILTER (WHERE kind='override'),
                          min(amount) FILTER (WHERE kind IS NULL),base),
                 min(amount) FILTER (WHERE kind='sale')) FROM choices
$$;

CREATE FUNCTION shop.store_variant_price(t text, product_key text, variant_key text, context jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
    WITH sets AS (
        SELECT v.id,ps.id AS price_set_id FROM public.product_variant v
        JOIN public.product_variant_price_set l ON l.variant_id=v.id AND l.deleted_at IS NULL
        JOIN public.price_set ps ON ps.id=l.price_set_id AND ps.deleted_at IS NULL
        WHERE v.product_id=product_key AND v.deleted_at IS NULL
          AND coalesce(v.metadata->>'external_id',v.id)=variant_key
    ), eligible AS (
        SELECT c.*,b.price_set_id FROM sets b CROSS JOIN LATERAL
            shop.price_choices(t,b.price_set_id,context->>'currency',1,context->>'region',context->'groups') c
    ), choices AS (
        SELECT * FROM eligible
        UNION ALL SELECT b.id,b.amount,NULL,NULL,NULL,NULL,b.price_set_id
        FROM sets s CROSS JOIN LATERAL shop.variant_base_price(s.id,context->>'currency') b
        WHERE NOT EXISTS (SELECT FROM eligible WHERE kind IS NULL)
    ), prices AS (
        SELECT kind,trim_scale(amount*100) AS amount,price_set_id,
            coalesce((SELECT pref.is_tax_inclusive FROM public.price_preference pref
                WHERE pref.deleted_at IS NULL AND (
                    (pref.attribute=shop.pid(t,'currency_code') AND pref.value=context->>'currency')
                    OR (pref.attribute=shop.pid(t,'region_id') AND pref.value=context->>'region_key'
                        AND EXISTS (SELECT FROM public.price_rule r WHERE r.price_id=choices.id
                            AND r.attribute='region_id' AND r.deleted_at IS NULL)))
                ORDER BY (pref.attribute=shop.pid(t,'region_id')) DESC,pref.id LIMIT 1),false) AS inclusive,
            jsonb_build_object('id',id,'price_list_id',list_id,'price_list_type',kind,
                'min_quantity',CASE WHEN maximum IS NULL THEN nullif(minimum,1) ELSE minimum END,'max_quantity',maximum) AS doc
        FROM choices
    ), original AS (
        SELECT * FROM prices WHERE kind IS DISTINCT FROM 'sale'
        ORDER BY kind NULLS LAST,amount,doc LIMIT 1
    ), calculated AS (
        SELECT * FROM original UNION ALL SELECT * FROM prices WHERE kind='sale'
        ORDER BY amount,kind NULLS FIRST,doc LIMIT 1
    )
    SELECT jsonb_build_object('id',o.price_set_id,'currency_code',context->>'currency',
        'is_original_price_price_list',o.kind IS NOT NULL,'is_original_price_tax_inclusive',o.inclusive,
        'original_amount',o.amount,'raw_original_amount',shop.raw(o.amount),'original_price',o.doc,
        'is_calculated_price_price_list',c.kind IS NOT NULL,'is_calculated_price_tax_inclusive',c.inclusive,
        'calculated_amount',c.amount,'raw_calculated_amount',shop.raw(c.amount),'calculated_price',c.doc)
    || CASE WHEN tax.factor IS NULL THEN '{}'::jsonb ELSE jsonb_build_object(
        'original_amount_with_tax',CASE WHEN o.inclusive THEN o.amount ELSE o.amount*tax.factor END,
        'original_amount_without_tax',CASE WHEN o.inclusive THEN o.amount/tax.factor ELSE o.amount END,
        'calculated_amount_with_tax',CASE WHEN c.inclusive THEN c.amount ELSE c.amount*tax.factor END,
        'calculated_amount_without_tax',CASE WHEN c.inclusive THEN c.amount/tax.factor ELSE c.amount END) END
    FROM original o CROSS JOIN calculated c
    LEFT JOIN LATERAL (
        SELECT 1+rate/10000 AS factor FROM shop.pricing_tax_line_rate(
            t,context->>'country',context->>'province',product_key)
        WHERE context->>'country' IS NOT NULL
    ) tax ON true
$$;
