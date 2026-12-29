CREATE FUNCTION shop.pricing_item_facts(t text, p public.product)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'product', jsonb_build_array(p.id, p.metadata->>'external_id', shop.pricing_rules_external(t, p.id)),
        'product_category', coalesce((
            SELECT jsonb_agg(alias.id)
            FROM public.product_category_product link
            JOIN public.product_category c ON c.id = link.product_category_id
                AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
            CROSS JOIN LATERAL (VALUES (c.id), (shop.pricing_rules_external(t, c.id))) alias(id)
            WHERE link.product_id = p.id
        ), '[]'::jsonb),
        'product_collection', coalesce((
            SELECT jsonb_build_array(c.id, shop.pricing_rules_external(t, c.id))
            FROM public.product_collection c
            WHERE c.id = p.collection_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        ), '[]'::jsonb),
        'product_type', coalesce((
            SELECT jsonb_build_array(y.id, shop.pricing_rules_external(t, y.id))
            FROM public.product_type y
            WHERE y.id = p.type_id AND y.deleted_at IS NULL AND y.metadata->>'tenant' = t
        ), '[]'::jsonb),
        'product_tag', coalesce((
            SELECT jsonb_agg(alias.id)
            FROM public.product_tags link
            JOIN public.product_tag tag ON tag.id = link.product_tag_id
                AND tag.deleted_at IS NULL AND tag.metadata->>'tenant' = t
            CROSS JOIN LATERAL (VALUES (tag.id), (shop.pricing_rules_external(t, tag.id))) alias(id)
            WHERE link.product_id = p.id
        ), '[]'::jsonb))
$$;

CREATE FUNCTION shop.pricing_discount(method public.promotion_application_method, basis numeric)
RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE method.type
        WHEN 'percentage' THEN trunc(basis * method.value / 100)
        WHEN 'fixed' THEN least(basis, trunc(method.value))
    END
$$;

CREATE FUNCTION shop.pricing_prorate(lines jsonb, discount numeric)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    WITH totals AS (
        SELECT l.id,
            sum(l.amount * l.quantity) OVER (ORDER BY l.id COLLATE "C") AS running,
            sum(l.amount * l.quantity) OVER () AS basis
        FROM jsonb_to_recordset(lines) l(id text, amount numeric, quantity numeric)
    ), shares AS (
        SELECT id, round(discount * running / nullif(basis, 0)) AS share
        FROM totals
    ), adjustments AS (
        SELECT id, share - lag(share, 1, 0::numeric) OVER (ORDER BY id COLLATE "C") AS amount
        FROM shares
    )
    SELECT coalesce(jsonb_object_agg(id, amount) FILTER (WHERE amount > 0), '{}'::jsonb)
    FROM adjustments
$$;

CREATE FUNCTION shop.pricing_item_discounts(
    method public.promotion_application_method, kind text, lines jsonb
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    targets jsonb;
    result jsonb := '{}'::jsonb;
    target_total numeric;
    buy_quantity numeric;
    target_quantity numeric;
    overlap_quantity numeric;
    needs numeric;
    available numeric;
    remaining numeric;
    line record;
    qty numeric;
    amount numeric;
BEGIN
    WITH qualified AS MATERIALIZED (
        SELECT l.id, l.quantity, l.amount,
            CASE WHEN kind = 'buyget' THEN
                shop.pricing_rules_match(method.promotion_id, method.id, 'buy_rules', 'items', l.facts)
            ELSE false END AS buys,
            l.discountable AND l.amount > 0 AND l.quantity >= coalesce(method.line_item_min_quantity, 1)
                AND shop.pricing_rules_match(method.promotion_id, method.id, 'target_rules', 'items', l.facts) AS receives
        FROM jsonb_to_recordset(lines)
             l(id text, quantity numeric, amount numeric, discountable boolean, facts jsonb)
    )
    SELECT coalesce(jsonb_agg(to_jsonb(q)) FILTER (WHERE receives), '[]'::jsonb),
        coalesce(sum(quantity) FILTER (WHERE buys), 0),
        coalesce(sum(quantity) FILTER (WHERE receives), 0),
        coalesce(sum(quantity) FILTER (WHERE buys AND receives), 0),
        coalesce(sum(amount * quantity) FILTER (WHERE receives), 0)
    INTO targets, buy_quantity, target_quantity, overlap_quantity, target_total
    FROM qualified q;

    IF method.allocation = 'across' THEN
        RETURN shop.pricing_prorate(targets, shop.pricing_discount(method, target_total));
    END IF;

    remaining := method.max_quantity;
    IF kind = 'buyget' THEN
        -- Units eligible for both roles count toward a single role per offer.
        needs := least(
            trunc(buy_quantity / method.buy_rules_min_quantity),
            trunc(target_quantity / method.apply_to_quantity),
            trunc((buy_quantity + target_quantity - overlap_quantity)
                / (method.buy_rules_min_quantity::numeric + method.apply_to_quantity)),
            trunc(remaining / method.apply_to_quantity));
        IF method.allocation = 'once' THEN needs := least(needs, 1); END IF;
        remaining := needs * method.apply_to_quantity;
        available := buy_quantity - needs * method.buy_rules_min_quantity;
    END IF;

    FOR line IN
        SELECT * FROM jsonb_to_recordset(targets) l(id text, amount numeric, quantity numeric, buys boolean)
        ORDER BY CASE WHEN method.target_selection_strategy = 'cheapest_first' THEN amount ELSE -amount END,
                 id COLLATE "C"
    LOOP
        EXIT WHEN remaining <= 0;
        qty := least(line.quantity, remaining, CASE WHEN line.buys THEN available END);
        CONTINUE WHEN qty <= 0;
        amount := qty * shop.pricing_discount(method, line.amount);
        IF amount > 0 THEN
            result := result || jsonb_build_object(line.id, amount);
        END IF;
        remaining := remaining - qty;
        IF line.buys THEN available := available - qty; END IF;
        EXIT WHEN kind = 'standard' AND method.allocation = 'once';
    END LOOP;
    RETURN result;
END
$$;

CREATE FUNCTION shop.pricing_offer(
    t text, promotion public.promotion, currency text, facts jsonb,
    identity jsonb, lines jsonb, subtotal numeric, delivery text
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    method public.promotion_application_method;
    budget public.promotion_campaign_budget;
    config jsonb := promotion.metadata->'_bloodline';
    eligible_lines jsonb;
    eligible_total numeric;
    savings jsonb := '{}'::jsonb;
    merchandise_discount numeric;
    shipping_discount numeric := 0;
    shipping_facts jsonb := '{}'::jsonb;
    discount numeric;
    budget_key text;
    rate numeric;
    minimum numeric;
    cap numeric;
BEGIN
    IF promotion.status <> 'active' OR promotion.is_tax_inclusive OR promotion.used >= 2147483647
        OR (promotion."limit" IS NOT NULL AND promotion.used >= promotion."limit")
        OR NOT shop.pricing_rules_match(promotion.id, NULL, 'rules', 'order', facts) THEN
        RETURN NULL;
    END IF;
    IF promotion.campaign_id IS NOT NULL AND NOT EXISTS (
        SELECT FROM public.promotion_campaign c
        WHERE c.id = promotion.campaign_id AND c.deleted_at IS NULL
          AND starts_with(c.campaign_identifier,t || ':')
          AND (c.starts_at IS NULL OR c.starts_at <= statement_timestamp())
          AND (c.ends_at IS NULL OR c.ends_at > statement_timestamp())
    ) THEN
        RETURN NULL;
    END IF;

    SELECT * INTO method FROM public.promotion_application_method m
    WHERE m.promotion_id = promotion.id AND m.deleted_at IS NULL;
    IF NOT FOUND OR method.value IS NULL OR method.value NOT BETWEEN 0 AND 100000000
        OR (method.type = 'percentage' AND method.value > 100)
        OR (method.currency_code IS NOT NULL AND method.currency_code IS DISTINCT FROM currency)
        OR (method.target_type <> 'order' AND method.allocation IS NULL) THEN
        RETURN NULL;
    END IF;
    IF promotion.type = 'buyget' THEN
        IF (method.target_type = 'items' AND method.allocation IN ('each','once')
            AND method.max_quantity >= method.apply_to_quantity
            AND method.apply_to_quantity > 0 AND method.buy_rules_min_quantity > 0
            AND EXISTS (SELECT FROM shop.pricing_rules_rows(promotion.id, method.id, 'buy_rules'))
            AND EXISTS (SELECT FROM shop.pricing_rules_rows(promotion.id, method.id, 'target_rules'))) IS NOT TRUE THEN
            RETURN NULL;
        END IF;
    ELSIF method.apply_to_quantity IS NOT NULL OR method.buy_rules_min_quantity IS NOT NULL
        OR EXISTS (SELECT FROM shop.pricing_rules_rows(promotion.id, method.id, 'buy_rules')) THEN
        RETURN NULL;
    END IF;

    IF method.target_type = 'order' THEN
        IF method.max_quantity IS NOT NULL OR method.line_item_min_quantity IS NOT NULL
            OR coalesce(method.allocation, 'across') <> 'across'
            OR EXISTS (SELECT FROM shop.pricing_rules_rows(promotion.id, method.id, 'target_rules')) THEN
            RETURN NULL;
        END IF;
        SELECT coalesce(jsonb_agg(l), '[]'::jsonb), coalesce(sum(l.quantity * l.amount), 0)
        INTO eligible_lines, eligible_total
        FROM jsonb_to_recordset(lines) l(id text, quantity numeric, amount numeric, discountable boolean)
        WHERE l.discountable;
        IF config->>'legacy_method' = 'true' THEN
            rate := (config->>'rate_bps')::numeric;
            minimum := (config->>'minimum')::numeric;
            cap := (config->>'cap')::numeric;
            IF rate IS NULL OR rate NOT BETWEEN 0 AND 10000 OR minimum IS NULL OR minimum NOT BETWEEN 0 AND subtotal
                OR cap IS NULL OR cap < 0 THEN RETURN NULL; END IF;
            merchandise_discount := least(trunc(subtotal * rate / 10000), nullif(cap, 0), subtotal - minimum, eligible_total);
        ELSE
            merchandise_discount := shop.pricing_discount(method, eligible_total);
        END IF;
        savings := shop.pricing_prorate(eligible_lines, merchandise_discount);
    ELSIF method.target_type = 'items' THEN
        savings := shop.pricing_item_discounts(method, promotion.type, lines);
        IF savings = '{}'::jsonb THEN RETURN NULL; END IF;
    ELSIF method.target_type = 'shipping_methods' THEN
        SELECT jsonb_build_object('shipping_option_type',
            jsonb_build_array(kind.id, shop.pricing_rules_external(t, kind.id)))
        INTO shipping_facts
        FROM public.shipping_option option
        JOIN public.shipping_option_type kind ON kind.id = option.shipping_option_type_id AND kind.deleted_at IS NULL
        WHERE option.id = shop.pid(t, delivery) AND option.metadata->>'tenant' = t AND option.deleted_at IS NULL;
        IF method.max_quantity = 0 OR NOT shop.pricing_rules_match(promotion.id, method.id, 'target_rules',
                'shipping-methods', coalesce(shipping_facts, '{}'::jsonb)) THEN
            RETURN NULL;
        END IF;
        shipping_discount := shop.pricing_discount(method, CASE WHEN subtotal >= 3000 THEN 0 ELSE 300 END);
    END IF;

    SELECT coalesce(sum(amount::numeric), 0) + shipping_discount INTO discount
    FROM jsonb_each_text(savings) AS entry(line_id, amount);
    SELECT b.* INTO budget FROM public.promotion_campaign_budget b
    WHERE b.campaign_id = promotion.campaign_id AND b.deleted_at IS NULL;
    IF FOUND THEN
        IF budget.type IN ('use_by_attribute', 'spend_by_attribute') THEN
            budget_key := identity->>shop.pricing_budget_attribute(budget.attribute);
        END IF;
        IF NOT shop.pricing_budget_allows(budget, currency, discount, budget_key) THEN RETURN NULL; END IF;
    END IF;

    RETURN jsonb_build_object('promotion_id', promotion.id, 'code', config->>'code', 'discount', discount,
        'budget_key', budget_key, 'line_discounts', savings, 'shipping_discount', shipping_discount);
END
$$;

CREATE FUNCTION shop.pricing_coupon(
    t text, coupon text, subtotal numeric, currency text, facts jsonb, identity jsonb, lines jsonb, delivery text
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    promotion public.promotion;
    applied jsonb;
    discount numeric := 0;
BEGIN
    IF subtotal IS NULL OR subtotal < 0 OR subtotal IN ('NaN'::numeric,'Infinity'::numeric)
        OR coupon IS NULL OR octet_length(coupon) > 255 THEN
        PERFORM shop.reject(400);
    END IF;
    IF coupon = '' THEN
        -- Code order breaks ties consistently across equivalent storage layouts.
        SELECT offer.applied INTO applied
        FROM public.promotion p
        CROSS JOIN LATERAL (SELECT shop.pricing_offer(t, p, currency, facts, identity, lines, subtotal, delivery)
            AS applied OFFSET 0) offer
        WHERE p.is_automatic AND p.status = 'active' AND p.deleted_at IS NULL
            AND p.metadata #>> '{_bloodline,tenant}' = t AND (offer.applied->>'discount')::numeric > 0
        ORDER BY (offer.applied->>'discount')::numeric DESC, p.code COLLATE "C", p.id COLLATE "C" LIMIT 1;
    ELSE
        SELECT p.* INTO promotion
        FROM public.promotion p
        WHERE p.code = t || ':' || coupon AND p.metadata #>> '{_bloodline,tenant}' = t AND p.deleted_at IS NULL;
        IF FOUND THEN
            IF promotion.is_automatic THEN PERFORM shop.reject(400); END IF;
            applied := shop.pricing_offer(t, promotion, currency, facts, identity, lines, subtotal, delivery);
            IF applied IS NULL THEN PERFORM shop.reject(400); END IF;
        ELSE
            IF coupon <> 'SAVE10' OR subtotal < 1000 THEN PERFORM shop.reject(400); END IF;
            discount := least(trunc(subtotal / 10), 500, subtotal - 1000);
        END IF;
    END IF;

    RETURN coalesce(applied, jsonb_build_object('code', coupon, 'discount', discount,
        'line_discounts', shop.pricing_prorate(lines, discount), 'shipping_discount', 0));
END
$$;
