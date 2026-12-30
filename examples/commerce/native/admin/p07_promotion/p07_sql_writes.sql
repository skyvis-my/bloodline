-- P07 Promotion Lane - SQL Write Paths
-- This file documents and extends the promotion/campaign write operations.
-- All core admin write paths are implemented in:
--   - native/admin/pricing/promos.sql (promotion CRUD)
--   - native/admin/pricing/rules.sql (rule batch operations)
--   - native/admin/pricing/campaigns.sql (campaign CRUD)
--   - native/sql/29_pricing.sql (redemption and budget tracking)

-- Helper to check if a promotion's usage limit would be exceeded by a redemption.
-- Returns true if the promotion can still be redeemed (used < limit or no limit).
CREATE FUNCTION shop.p07_promotion_can_redeem(promotion_id text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.promotion p
        WHERE p.id = promotion_id AND p.deleted_at IS NULL
          AND (p."limit" IS NULL OR p.used < p."limit")
    );
$$;

-- Helper to get the current usage count for a promotion.
CREATE FUNCTION shop.p07_promotion_used(promotion_id text)
RETURNS integer LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce((SELECT used FROM public.promotion WHERE id = promotion_id AND deleted_at IS NULL), 0);
$$;

-- Helper to get the current campaign budget used amount.
CREATE FUNCTION shop.p07_campaign_budget_used(campaign_id text)
RETURNS numeric LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce((SELECT used FROM public.promotion_campaign_budget
                     WHERE campaign_id = campaign_id AND deleted_at IS NULL), 0);
$$;

-- Document the write invariants for promotion limits.
-- These are enforced in:
--   - shop.pricing_offer (coupons.sql:132-133): checks used >= limit during cart pricing
--   - shop.pricing_redeem (29_pricing.sql:55-60): increments used and checks limit at checkout
--   - shop.api_pricerules_create (promos.sql:394-397): prevents automatic + limit
--   - shop.api_post_promotions_one (promos.sql:665-668): prevents limit < used on update

-- Document the write invariants for campaign budgets.
-- These are enforced in:
--   - shop.pricing_budget_allows (29_pricing.sql:27-41): checks budget limits during pricing
--   - shop.pricing_redeem (29_pricing.sql:62-81): increments budget used at checkout
--   - shop.api_campaigns_create (campaigns.sql:292-314): creates campaign with budget
--   - shop.api_post_campaigns_one (campaigns.sql:321-354): updates campaign budget limit
