-- Promotion changes and redemptions for a tenant take this lock before reading
-- the promotion or campaign. Checkout then recalculates on a fresh snapshot.
CREATE FUNCTION shop.pricing_lock_promotions(t text, writing boolean DEFAULT true) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE lock_id bigint := hashtextextended('pricing:promotions:' || t, 0);
BEGIN
    IF writing THEN
        PERFORM pg_advisory_xact_lock(lock_id);
    ELSE
        PERFORM pg_advisory_xact_lock_shared(lock_id);
    END IF;
END;
$$;

CREATE FUNCTION shop.pricing_budget_cost(kind text, discount numeric)
RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE kind WHEN 'usage' THEN 1 WHEN 'use_by_attribute' THEN 1
        WHEN 'spend' THEN discount WHEN 'spend_by_attribute' THEN discount END
$$;

CREATE FUNCTION shop.pricing_budget_attribute(attribute text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE attribute WHEN 'customer_id' THEN 'customer_id' WHEN 'customer.id' THEN 'customer_id'
        WHEN 'email' THEN 'email' WHEN 'customer.email' THEN 'email' WHEN 'customer_email' THEN 'email' END
$$;

CREATE FUNCTION shop.pricing_budget_allows(
    budget public.promotion_campaign_budget, currency text, discount numeric, attribute_value text,
    pending numeric DEFAULT 0
) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT (shop.pricing_budget_cost(budget.type, discount) IS NOT NULL
        AND (budget.currency_code IS NULL OR budget.currency_code = currency)
        AND CASE WHEN budget.type IN ('use_by_attribute','spend_by_attribute') THEN
            attribute_value IS NOT NULL AND (budget."limit" IS NULL OR budget."limit" >=
                pending + shop.pricing_budget_cost(budget.type, discount) + coalesce((
                    SELECT usage.used FROM public.promotion_campaign_budget_usage usage
                    WHERE usage.budget_id = budget.id AND usage.attribute_value = $4 AND usage.deleted_at IS NULL
                ), 0))
        ELSE budget."limit" IS NULL OR budget.used + pending + shop.pricing_budget_cost(budget.type, discount) <= budget."limit"
        END) IS TRUE
$$;

CREATE FUNCTION shop.pricing_redeem(t text, currency text, applied jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    promotion_id text := applied->>'promotion_id';
    budget_key text := applied->>'budget_key';
    campaign text;
    budget public.promotion_campaign_budget;
    discount numeric := (applied->>'discount')::numeric;
    cost numeric;
BEGIN
    IF promotion_id IS NULL THEN RETURN; END IF;

    UPDATE public.promotion p SET used = p.used + 1
    WHERE p.id = promotion_id AND p.deleted_at IS NULL AND p.status = 'active'
      AND p.metadata #>> '{_bloodline,tenant}' = t AND p.used < 2147483647
      AND (p."limit" IS NULL OR p.used < p."limit")
    RETURNING p.campaign_id INTO campaign;
    IF NOT FOUND THEN PERFORM shop.reject(412); END IF;
    IF campaign IS NULL THEN RETURN; END IF;

    SELECT b.* INTO budget
    FROM public.promotion_campaign_budget b
    WHERE b.campaign_id = campaign AND b.deleted_at IS NULL;
    IF NOT FOUND THEN RETURN; END IF;

    IF NOT shop.pricing_budget_allows(budget, currency, discount, budget_key) THEN
        PERFORM shop.reject(412);
    END IF;
    cost := shop.pricing_budget_cost(budget.type, discount);
    IF budget.type IN ('use_by_attribute','spend_by_attribute') THEN
        INSERT INTO public.promotion_campaign_budget_usage AS usage (id, budget_id, attribute_value, used, raw_used)
        VALUES (shop.uid('probudgusg_'), budget.id, budget_key, cost, shop.raw(cost))
        ON CONFLICT (attribute_value, budget_id) WHERE deleted_at IS NULL DO UPDATE
        SET used = usage.used + EXCLUDED.used, raw_used = shop.raw(usage.used + EXCLUDED.used),
            updated_at = statement_timestamp();
    END IF;
    UPDATE public.promotion_campaign_budget b
    SET used = b.used + cost, raw_used = shop.raw(b.used + cost), updated_at = statement_timestamp()
    WHERE b.id = budget.id AND b.deleted_at IS NULL;
END;
$$;

GRANT UPDATE (used) ON public.promotion TO shop;
GRANT UPDATE (used, raw_used, updated_at) ON public.promotion_campaign_budget TO shop;
GRANT SELECT (id, budget_id, attribute_value, used, deleted_at), INSERT, UPDATE (used, raw_used, updated_at)
    ON public.promotion_campaign_budget_usage TO shop;
