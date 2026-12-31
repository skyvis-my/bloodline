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
            sum(coalesce(l.remaining, l.amount * l.quantity)) OVER (ORDER BY l.id COLLATE "C") AS running,
            sum(coalesce(l.remaining, l.amount * l.quantity)) OVER () AS basis
        FROM jsonb_to_recordset(lines) l(id text, amount numeric, quantity numeric, remaining numeric)
    ), shares AS (
        SELECT id, round(discount * running / nullif(basis, 0), greatest(min_scale(basis),min_scale(discount))) AS share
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
    basis numeric;
BEGIN
    WITH qualified AS MATERIALIZED (
        SELECT l.id, l.quantity, l.amount, coalesce(l.remaining, l.amount * l.quantity) AS balance,
            CASE WHEN kind = 'buyget' THEN
                shop.pricing_rules_match(method.promotion_id, method.id, 'buy_rules', 'items', l.facts)
            ELSE false END AS buys,
            l.discountable AND coalesce(l.remaining, l.amount * l.quantity) > 0
                AND l.quantity >= coalesce(method.line_item_min_quantity, 1)
                AND shop.pricing_rules_match(method.promotion_id, method.id, 'target_rules', 'items', l.facts) AS receives
        FROM jsonb_to_recordset(lines)
             l(id text, quantity numeric, amount numeric, discountable boolean, facts jsonb, remaining numeric)
    )
    SELECT coalesce(jsonb_agg(to_jsonb(q) || jsonb_build_object('remaining', q.balance)) FILTER (WHERE receives), '[]'::jsonb),
        coalesce(sum(quantity) FILTER (WHERE buys), 0),
        coalesce(sum(quantity) FILTER (WHERE receives), 0),
        coalesce(sum(quantity) FILTER (WHERE buys AND receives), 0),
        coalesce(sum(q.balance) FILTER (WHERE q.receives), 0)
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
        SELECT * FROM jsonb_to_recordset(targets) l(id text, amount numeric, quantity numeric, buys boolean, balance numeric)
        ORDER BY CASE WHEN (kind = 'standard' AND method.allocation = 'once') OR method.target_selection_strategy = 'cheapest_first'
                      THEN l.balance / l.quantity ELSE -l.balance / l.quantity END,
                 l.id COLLATE "C"
    LOOP
        EXIT WHEN remaining <= 0;
        qty := least(line.quantity, remaining, CASE WHEN line.buys THEN available END);
        CONTINUE WHEN qty <= 0;
        basis := trunc(line.balance * qty / line.quantity);
        IF method.type = 'fixed' THEN
            amount := least(basis, qty * trunc(method.value));
        ELSIF line.balance = line.amount * line.quantity THEN
            amount := qty * shop.pricing_discount(method, line.amount);
        ELSE
            amount := shop.pricing_discount(method, basis);
        END IF;
        IF amount > 0 THEN
            result := result || jsonb_build_object(line.id, amount);
        END IF;
        remaining := remaining - qty;
        IF line.buys THEN available := available - qty; END IF;
        -- A once allocation shares its unit limit across all qualifying lines.
    END LOOP;
    RETURN result;
END
$$;

CREATE FUNCTION shop.pricing_offer(
    t text, promotion public.promotion, currency text, facts jsonb,
    identity jsonb, lines jsonb, subtotal numeric, delivery text, shipping numeric,
    pending jsonb DEFAULT '{}'::jsonb, allow_zero_item boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    method public.promotion_application_method;
    budget public.promotion_campaign_budget;
    config jsonb := promotion.metadata->'_bloodline';
    eligible_lines jsonb;
    eligible_total numeric;
    savings jsonb := '{}'::jsonb;
    adjustments jsonb;
    merchandise_discount numeric;
    shipping_discount numeric := 0;
    shipping_facts jsonb := '{}'::jsonb;
    discount numeric;
    budget_key text;
    rate numeric;
    minimum numeric;
    cap numeric;
BEGIN
    IF promotion.status <> 'active' OR promotion.used >= 2147483647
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
    ELSIF method.buy_rules_min_quantity IS NOT NULL
        OR EXISTS (SELECT FROM shop.pricing_rules_rows(promotion.id, method.id, 'buy_rules')) THEN
        RETURN NULL;
    END IF;

    IF method.target_type = 'order' THEN
        IF method.max_quantity IS NOT NULL OR method.line_item_min_quantity IS NOT NULL
            OR coalesce(method.allocation, 'across') <> 'across'
            OR EXISTS (SELECT FROM shop.pricing_rules_rows(promotion.id, method.id, 'target_rules')) THEN
            RETURN NULL;
        END IF;
        SELECT coalesce(jsonb_agg(l), '[]'::jsonb), coalesce(sum(coalesce(l.remaining, l.quantity * l.amount)), 0)
        INTO eligible_lines, eligible_total
        FROM jsonb_to_recordset(lines) l(id text, quantity numeric, amount numeric, discountable boolean, remaining numeric)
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
        IF savings = '{}'::jsonb THEN
            -- An explicit item offer can still qualify after preceding offers
            -- exhaust its discountable balance. It has no redemption then.
            IF NOT allow_zero_item OR shop.pricing_item_discounts(method, promotion.type,
                (SELECT jsonb_agg(line - 'remaining') FROM jsonb_array_elements(lines) AS items(line))) = '{}'::jsonb THEN
                RETURN NULL;
            END IF;
        END IF;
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
        shipping_discount := shop.pricing_discount(method, shipping);
    END IF;

    -- Fixed tax-exclusive adjustments reduce the taxable base. Keep their
    -- face value separate from the gross saving on tax-inclusive items.
    IF method.target_type = 'items' AND NOT promotion.is_tax_inclusive THEN
        SELECT coalesce(jsonb_object_agg(l.id, CASE WHEN method.type = 'fixed' THEN
                    least(coalesce(l.remaining, l.amount*l.quantity), round(v.amount * (1 + coalesce(l.included_rate,0)/10000)))
                ELSE v.amount END), '{}'),
            coalesce(jsonb_object_agg(l.id, CASE WHEN method.type = 'percentage' THEN
                    v.amount / (1 + coalesce(l.included_rate,0)/10000) ELSE v.amount END), '{}')
        INTO savings, adjustments
        FROM jsonb_to_recordset(lines) l(id text, amount numeric, quantity numeric, remaining numeric, included_rate numeric)
        CROSS JOIN LATERAL (SELECT (savings->>l.id)::numeric AS amount) v
        WHERE savings ? l.id;
    END IF;

    SELECT coalesce(sum(amount::numeric), 0) + shipping_discount INTO discount
    FROM jsonb_each_text(savings) AS entry(line_id, amount);
    SELECT b.* INTO budget FROM public.promotion_campaign_budget b
    WHERE b.campaign_id = promotion.campaign_id AND b.deleted_at IS NULL;
    IF FOUND THEN
        IF budget.type IN ('use_by_attribute', 'spend_by_attribute') THEN
            budget_key := identity->>shop.pricing_budget_attribute(budget.attribute);
        END IF;
        IF NOT shop.pricing_budget_allows(budget, currency, discount, budget_key,
            coalesce((pending->>budget.id)::numeric, 0)) THEN RETURN NULL; END IF;
    END IF;

    RETURN jsonb_build_object('promotion_id', promotion.id, 'code', config->>'code', 'discount', discount,
        'is_automatic', promotion.is_automatic, 'is_tax_inclusive', promotion.is_tax_inclusive,
        'method_type', method.type, 'method_value', method.value, 'method_currency', method.currency_code,
        'budget_key', budget_key, 'budget_id', budget.id, 'campaign_id', promotion.campaign_id,
        'line_discounts', savings, 'adjustments', adjustments, 'shipping_discount', shipping_discount,
        'budget_cost', shop.pricing_budget_cost(budget.type, discount));
END
$$;

CREATE FUNCTION shop.pricing_coupon(
    t text, coupon text, subtotal numeric, currency text, facts jsonb, identity jsonb, lines jsonb, delivery text, shipping numeric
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
        CROSS JOIN LATERAL (SELECT shop.pricing_offer(t, p, currency, facts, identity, lines, subtotal, delivery, shipping)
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
            applied := shop.pricing_offer(t, promotion, currency, facts, identity, lines, subtotal, delivery, shipping);
            IF applied IS NULL THEN PERFORM shop.reject(400); END IF;
        ELSE
            IF coupon <> 'SAVE10' OR subtotal < 1000 THEN PERFORM shop.reject(400); END IF;
            discount := least(trunc(subtotal / 10), 500, subtotal - 1000);
        END IF;
    END IF;

    RETURN coalesce(applied - 'budget_cost', jsonb_build_object('code', coupon, 'discount', discount,
        'line_discounts', shop.pricing_prorate(lines, discount), 'shipping_discount', 0));
END
$$;

CREATE FUNCTION shop.pricing_coupon_codes(details jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    codes jsonb := details->'coupons';
BEGIN
    IF codes IS NULL THEN
        IF jsonb_typeof(details->'coupon') IS DISTINCT FROM 'string'
            OR octet_length(details->>'coupon') > 255 THEN
            PERFORM shop.reject(400);
        END IF;
        RETURN NULL;
    END IF;

    IF details ? 'coupon' OR jsonb_typeof(codes) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(codes) > 16 OR EXISTS (
        SELECT FROM jsonb_array_elements(codes) AS code(value)
        WHERE jsonb_typeof(value) <> 'string' OR octet_length(value #>> '{}') NOT BETWEEN 1 AND 255
    ) OR (SELECT count(DISTINCT value) FROM jsonb_array_elements(codes)) <> jsonb_array_length(codes) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN codes;
END
$$;

CREATE FUNCTION shop.pricing_stack(
    held public.cart, details jsonb, area text, codes jsonb, facts jsonb,
    identity jsonb, lines jsonb, subtotal numeric, merchandise_only boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    candidate record;
    applied jsonb;
    offers jsonb := '[]'::jsonb;
    pending jsonb := '{}'::jsonb;
    line_discounts jsonb := '{}'::jsonb;
    remaining_lines jsonb := lines;
    delivery jsonb;
    shipping_discount numeric := 0;
    merchandise_discount numeric := 0;
    savings numeric;
    eligible_lines jsonb;
    budget_id text;
BEGIN
    SELECT jsonb_agg(line || jsonb_build_object('original', gross.amount, 'remaining', gross.amount))
    INTO remaining_lines
    FROM jsonb_array_elements(lines) AS items(line)
    CROSS JOIN LATERAL (SELECT (line->>'amount')::numeric * (line->>'quantity')::numeric AS amount) gross;

    -- Explicit codes run in request order within each phase. Automatic codes
    -- follow in code order. Delivery fees are resolved after merchandise.
    FOR candidate IN
        WITH choices AS (
            SELECT code, position
            FROM jsonb_array_elements_text(codes) WITH ORDINALITY AS manual(code, position)
            UNION ALL
            SELECT p.metadata #>> '{_bloodline,code}', NULL::bigint
            FROM public.promotion p
            WHERE p.is_automatic AND p.status = 'active' AND p.deleted_at IS NULL
              AND p.metadata #>> '{_bloodline,tenant}' = t
              AND NOT codes ? (p.metadata #>> '{_bloodline,code}')
        )
        SELECT p AS promotion, choices.code, choices.position,
            coalesce(m.target_type = 'shipping_methods', false) AS ships
        FROM choices
        LEFT JOIN public.promotion p ON p.code = t || ':' || choices.code AND p.deleted_at IS NULL
            AND p.metadata #>> '{_bloodline,tenant}' = t
        LEFT JOIN public.promotion_application_method m ON m.promotion_id = p.id AND m.deleted_at IS NULL
        ORDER BY ships, choices.position NULLS LAST, choices.code COLLATE "C"
    LOOP
        IF candidate.position IS NOT NULL AND (candidate.promotion).is_automatic THEN
            PERFORM shop.reject(400);
        END IF;
        CONTINUE WHEN merchandise_only AND candidate.ships;
        IF candidate.ships AND delivery IS NULL THEN
            delivery := shop.delivery_option(held, details, subtotal, subtotal - merchandise_discount, area);
        END IF;

        IF (candidate.promotion).id IS NOT NULL THEN
            applied := shop.pricing_offer(t, candidate.promotion, held.currency_code, facts, identity, remaining_lines,
                subtotal, CASE WHEN delivery ? 'name' THEN delivery->>'id' END,
                (delivery->>'amount')::numeric - shipping_discount, pending, candidate.position IS NOT NULL);
        ELSIF candidate.code = 'SAVE10' AND subtotal >= 1000 THEN
            SELECT coalesce(jsonb_agg(line), '[]'::jsonb),
                least(trunc((subtotal - merchandise_discount) / 10), 500,
                    greatest(subtotal - merchandise_discount - 1000, 0),
                    coalesce(sum((line->>'remaining')::numeric), 0))
            INTO eligible_lines, savings
            FROM jsonb_array_elements(remaining_lines) AS items(line)
            WHERE (line->>'discountable')::boolean;
            applied := jsonb_build_object('code', candidate.code, 'discount', savings, 'shipping_discount', 0,
                'line_discounts', shop.pricing_prorate(eligible_lines, savings));
        ELSE
            applied := NULL;
        END IF;
        IF applied IS NULL THEN
            -- A retired or newly ineligible code cannot make a saved cart unreadable.
            IF candidate.position IS NOT NULL AND NOT merchandise_only THEN PERFORM shop.reject(400); END IF;
            CONTINUE;
        END IF;
        savings := (applied->>'discount')::numeric;
        CONTINUE WHEN savings <= 0;

        offers := offers || jsonb_build_array(applied);
        budget_id := applied->>'budget_id';
        IF budget_id IS NOT NULL THEN
            pending := pending || jsonb_build_object(budget_id,
                coalesce((pending->>budget_id)::numeric, 0) + (applied->>'budget_cost')::numeric);
        END IF;
        IF candidate.ships THEN
            shipping_discount := shipping_discount + savings;
        ELSE
            merchandise_discount := merchandise_discount + savings;
            SELECT jsonb_agg(line || jsonb_build_object('remaining', (line->>'remaining')::numeric
                - coalesce((applied->'line_discounts'->>(line->>'id'))::numeric, 0)))
            INTO remaining_lines FROM jsonb_array_elements(remaining_lines) AS items(line);
        END IF;
    END LOOP;

    SELECT coalesce(jsonb_object_agg(line->>'id', (line->>'original')::numeric - (line->>'remaining')::numeric)
        FILTER (WHERE (line->>'original')::numeric > (line->>'remaining')::numeric), '{}'::jsonb)
    INTO line_discounts FROM jsonb_array_elements(remaining_lines) AS items(line);
    RETURN jsonb_build_object('offers', offers, 'line_discounts', line_discounts,
        'discount', merchandise_discount + shipping_discount, 'shipping_discount', shipping_discount);
END
$$;
