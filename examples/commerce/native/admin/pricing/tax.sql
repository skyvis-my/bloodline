CREATE FUNCTION shop.pricing_tax_references(t text, product_key text)
RETURNS TABLE (reference text, target text, external_id text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH item AS (
        SELECT p.id, p.type_id, p.collection_id, p.metadata->>'external_id' AS external_id
        FROM public.product p WHERE p.id = product_key AND p.deleted_at IS NULL AND p.metadata->>'tenant' = t
    )
    SELECT 'product', p.id, p.external_id FROM item p
    UNION ALL
    SELECT 'product_type', kind.id, shop.pricing_rules_external(t, kind.id)
    FROM item p JOIN public.product_type kind ON kind.id = p.type_id
    WHERE kind.deleted_at IS NULL AND kind.metadata->>'tenant' = t
    UNION ALL
    SELECT 'product_collection', collection.id, shop.pricing_rules_external(t, collection.id)
    FROM item p JOIN public.product_collection collection ON collection.id = p.collection_id
    WHERE collection.deleted_at IS NULL AND collection.metadata->>'tenant' = t
    UNION ALL
    SELECT 'product_category', category.id, shop.pricing_rules_external(t, category.id)
    FROM item p
    JOIN public.product_category_product link ON link.product_id = p.id
    JOIN public.product_category category ON category.id = link.product_category_id
    WHERE category.deleted_at IS NULL AND category.metadata->>'tenant' = t
    UNION ALL
    SELECT 'product_tag', tag.id, shop.pricing_rules_external(t, tag.id)
    FROM item p
    JOIN public.product_tags link ON link.product_id = p.id
    JOIN public.product_tag tag ON tag.id = link.product_tag_id
    WHERE tag.deleted_at IS NULL AND tag.metadata->>'tenant' = t
$$;

CREATE FUNCTION shop.pricing_tax_line_rate(t text, destination text, province text, product_key text)
RETURNS TABLE (id text, rate numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH target_refs AS MATERIALIZED (
        SELECT * FROM shop.pricing_tax_references(t, product_key)
    ), eligible AS (
        SELECT r.id, r.updated_at, r.rate::numeric, r.code, r.is_default,
            z.metadata->>'kind' = 'tax_region' AND z.province_code IS NOT NULL AS local,
            EXISTS (
                SELECT FROM public.tax_rate_rule rule
                WHERE rule.tax_rate_id = r.id AND rule.deleted_at IS NULL AND rule.metadata->>'tenant' = t
            ) AS restricted,
            EXISTS (
                SELECT FROM public.tax_rate_rule rule
                JOIN target_refs ref ON ref.reference = rule.reference
                    AND rule.metadata->>'reference_id' IN (ref.target, ref.external_id)
                WHERE rule.tax_rate_id = r.id AND rule.deleted_at IS NULL AND rule.metadata->>'tenant' = t
            ) AS matched
        FROM public.tax_rate r
        JOIN public.tax_region z ON z.id = r.tax_region_id
        WHERE r.metadata->>'tenant' = t AND z.metadata->>'tenant' = t
          AND r.deleted_at IS NULL AND z.deleted_at IS NULL
          AND coalesce(z.metadata->>'country', z.country_code) = destination
          AND (z.metadata->>'kind' = 'rate_country' OR (z.metadata->>'kind' = 'tax_region'
            AND (z.province_code IS NULL OR z.province_code = province)
            AND (z.parent_id IS NULL OR EXISTS (
                SELECT FROM public.tax_region parent
                WHERE parent.id = z.parent_id AND parent.deleted_at IS NULL
                    AND parent.metadata->>'tenant' = t AND parent.metadata->>'country' = destination
            ))))
          AND r.rate BETWEEN 0 AND 10000
    )
    SELECT e.id, e.rate FROM eligible e
    WHERE e.matched OR (NOT e.restricted AND (e.code = 'standard' OR e.is_default))
    ORDER BY e.local DESC, e.matched DESC, e.updated_at DESC, e.id COLLATE "C"
    LIMIT 1
$$;

CREATE FUNCTION shop.pricing_line_tax(t text, country text, province text, region text, money text,
                                     amounts jsonb, subtotal numeric, net numeric, line_discounts jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    destination text := lower(country COLLATE "C");
    region_key text;
    fallback_rate numeric;
    rate_bps numeric;
    tax numeric;
    lines jsonb;
    missing bigint;
    inclusive boolean;
BEGIN
    IF (destination ~ '^[a-z]{2}$' AND money ~ '^[a-z]{3}$' AND net BETWEEN 0 AND subtotal) IS NOT TRUE THEN
        PERFORM shop.reject(400);
    END IF;

    -- The seeded Home row describes the default US policy. Let configured
    -- regions win over that baseline until an administrator revises it.
    SELECT (z.metadata->>'rate')::numeric INTO rate_bps
    FROM public.tax_region z
    WHERE z.metadata->>'tenant' = t AND z.metadata->>'kind' = 'priced'
        AND z.deleted_at IS NULL AND z.country_code = destination
        AND z.metadata->>'currency' = money
        AND NOT (t = 'demo' AND z.id = 'home' AND destination = 'us' AND money = 'usd'
            AND z.metadata->>'rate' = '500' AND z.created_by IS NULL AND z.updated_at = z.created_at)
    ORDER BY z.updated_at DESC, z.id
    LIMIT 1;

    SELECT coalesce(r.metadata->>'external_id', r.id), (r.metadata->>'tax_bps')::numeric
    INTO region_key, fallback_rate
    FROM public.region r
    WHERE r.id = region AND r.deleted_at IS NULL AND r.currency_code = money
        AND (r.metadata->>'tenant' = t OR (r.id = 'reg_us' AND destination = 'us'
            AND r.metadata->>'tenant' IS NULL));

    fallback_rate := coalesce(rate_bps, fallback_rate, CASE WHEN destination = 'us' THEN 500 END);
    SELECT p.is_tax_inclusive INTO inclusive
    FROM public.price_preference p
    WHERE p.deleted_at IS NULL AND (
        (p.attribute = shop.pid(t, 'region_id') AND p.value = region_key)
        OR (p.attribute = shop.pid(t, 'currency_code') AND lower(p.value COLLATE "C") = money)
    )
    ORDER BY (p.attribute = shop.pid(t, 'region_id')) DESC, (p.value = money) DESC, p.id
    LIMIT 1;

    -- Keep the cent rounding at the rate level and distribute its cents by line ID.
    -- The order uses the same amounts when it writes tax lines.
    WITH taxable AS (
        SELECT id, product_id, gross - coalesce((line_discounts->>id)::numeric, 0) AS amount
        FROM jsonb_to_recordset(amounts) AS line(id text, product_id text, gross numeric)
    ), products AS MATERIALIZED (
        SELECT p.product_id, selected.id AS rate_id, coalesce(selected.rate, fallback_rate) AS rate
        FROM (SELECT DISTINCT product_id FROM taxable) p
        LEFT JOIN LATERAL shop.pricing_tax_line_rate(t, destination, province, p.product_id) selected ON true
    ), running AS (
        SELECT l.id, p.rate_id, p.rate, l.amount,
            sum(l.amount) OVER (PARTITION BY p.rate ORDER BY l.id COLLATE "C") AS cumulative
        FROM taxable l JOIN products p ON p.product_id IS NOT DISTINCT FROM l.product_id
    ), assessed AS (
        SELECT id, rate_id, rate, CASE WHEN inclusive THEN 0
            ELSE round(cumulative * rate * 0.0001) - round((cumulative - amount) * rate * 0.0001)
            END AS amount
        FROM running
    )
    SELECT sum(amount), jsonb_object_agg(id, jsonb_build_object('id', rate_id, 'rate', rate, 'amount', amount)),
        count(*) FILTER (WHERE rate IS NULL)
    INTO tax, lines, missing FROM assessed;
    IF missing > 0 THEN PERFORM shop.reject(400); END IF;
    RETURN jsonb_build_object('total', tax, 'lines', lines, 'inclusive', coalesce(inclusive, false));
END;
$$;

CREATE FUNCTION shop.pricing_tax(held public.cart, country text, province text, region text,
                                units jsonb, subtotal numeric, net numeric, line_discounts jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.pricing_line_tax(held.metadata->>'tenant', country, province, region, held.currency_code,
        jsonb_agg(jsonb_build_object('id', line.id, 'product_id', line.product_id,
            'gross', line.quantity * (units->>line.id)::numeric * 100)), subtotal, net, line_discounts)
    FROM public.cart_line_item line WHERE line.cart_id = held.id AND line.deleted_at IS NULL;
$$;
