-- p03_sql_policy.sql — Authorization and policy enforcement documentation for store cart operations.
-- This file documents the authorization layer used by the cart lifecycle and provides
-- supplementary policy helpers that complement the validation functions in p03_sql_validate.sql.
-- All identifiers are prefixed with p03_ to avoid collision with other lanes.
--
-- NOTE: Core validation functions (channel scope, country validation, promotion codes,
-- line ownership, customer auth) are implemented in p03_sql_validate.sql. This file
-- focuses on higher-level policy composition and documentation.

-- ============================================================================
-- 1. Cart access control (implemented in 00_core.sql)
-- ============================================================================
-- shop.cart_access(c, t, who) verifies:
--   - Tenant match: c.metadata->>'tenant' = t
--   - Subject match: c.metadata->>'subject' = who
--   - Store key match: coalesce(c.metadata->>'store_key','') = current_setting('shop.store_key',true)
--   - Channel scoping: nullif(current_setting('shop.channels',true),'')::jsonb ? c.sales_channel_id
--   - Not deleted: c.deleted_at IS NULL
--
-- This function is called by:
--   - shop.cart_get (read-only cart retrieval)
--   - shop.owned (mutation lock with FOR UPDATE)
--   - shop.owned_read (read lock with completion check)
--
-- Upstream parity: Medusa's cart middleware enforces tenant isolation and
-- publishable key scoping. Native uses session-level GUCs set by
-- shop.enter_scope during request dispatch.

-- ============================================================================
-- 2. Ownership locks (implemented in 00_core.sql)
-- ============================================================================
-- shop.owned(t, who, rid) — Mutation lock:
--   - SELECT ... FOR UPDATE on cart row
--   - Rejects 404 if cart not found or access denied
--   - Rejects 409 if cart.completed_at IS NOT NULL
--
-- shop.owned_read(t, who, rid) — Read lock:
--   - SELECT without FOR UPDATE
--   - Same rejection logic as owned()
--
-- Used by all cart mutation endpoints:
--   - add_line, edit_line, delete_line (21_lines.sql)
--   - quote (22_quote.sql)
--   - contact, link_customer (66_contacts.sql)
--   - delivery_select, delivery_taxes, delivery_add, delivery_clear (67_delivery.sql)
--   - checkout (30_checkout.sql)
--
-- Upstream parity: Medusa uses TypeORM transactions with explicit ownership
-- checks. Native uses PostgreSQL row-level locks with session predicates.

-- ============================================================================
-- 3. Sales channel scoping (implemented in 02_scope.sql)
-- ============================================================================
-- shop.channel_allows(product_key, chosen) verifies:
--   - If no publishable key (store_key = ''), allows all channels
--   - Otherwise checks product_sales_channel membership against allowed channels
--   - Respects channel disabled flag and tenant isolation
--
-- shop.enter_scope(t, who, handle, cart_key) sets session GUCs:
--   - shop.store_key: the publishable key handle (pk_xxx)
--   - shop.channels: JSON array of allowed sales channel IDs
--   - Validates key exists, is not revoked, and cart belongs to key
--
-- Used by:
--   - cart_create: validates sales_channel_id against key scope
--   - add_line, edit_line: checks product channel membership
--   - checkout: verifies all cart lines are channel-accessible
--
-- Upstream parity: Medusa's publishable key middleware injects allowed
-- sales channels into the request context. Native uses SET CONFIG.

-- ============================================================================
-- 4. Concurrent promotion protection (implemented in 29_pricing.sql)
-- ============================================================================
-- shop.pricing_lock_promotions(t, writing) uses PostgreSQL advisory locks:
--   - Exclusive lock for writes (checkout, quote)
--   - Shared lock for reads (preview)
--   - Lock ID derived from tenant: hashtextextended('pricing:promotions:' || t, 0)
--
-- Prevents duplicate promotion adjustments from concurrent requests.
-- Called by:
--   - shop.quote (exclusive, before pricing snapshot)
--   - shop.checkout (exclusive, before redemption)
--   - shop.cart_change_promotion_codes (implicit via quote path)
--
-- Upstream parity: Medusa uses workflow-level locking. Native uses
-- transaction-scoped advisory locks.

-- ============================================================================
-- 5. Validation helpers (implemented in p03_sql_validate.sql)
-- ============================================================================
-- The following validation functions are implemented in p03_sql_validate.sql:
--
-- - shop.p03_validate_channel_scope(t, channel_key, handle) — Publishable key scoping
-- - shop.p03_validate_currency_region(currency_code, region_currency) — Currency match
-- - shop.p03_validate_country_in_region(country_code, region_name, region_countries) — Country validation
-- - shop.p03_assert_cart_not_completed(cart_id, completed_at) — Completion guard
-- - shop.p03_assert_cart_has_items(cart_id, item_count) — Empty cart check
-- - shop.p03_assert_shipping_country_for_taxes(cart_id, automatic_taxes, country_code) — Tax country
-- - shop.p03_assert_shipping_for_physical_items(cart_id, has_physical, shipping_count) — Shipping required
-- - shop.p03_assert_shipping_profiles_satisfied(cart_id, unsatisfied) — Profile compatibility
-- - shop.p03_validate_promotion_code(code, exists_flag) — Promotion existence
-- - shop.p03_assert_variant_has_price(variant_id, has_price) — Variant pricing
-- - shop.p03_assert_shipping_option_has_price(option_id, has_price) — Shipping pricing
-- - shop.p03_assert_shipping_option_valid(option_id, is_valid) — Shipping option validity
-- - shop.p03_validate_line_ownership(cart_id, line_id, t, who) — Line ownership
-- - shop.p03_assert_customer_auth(actor_type) — Customer authentication
-- - shop.p03_get_cart_or_reject(cart_id) — Cart existence

-- ============================================================================
-- 6. p03-specific policy composition helpers
-- ============================================================================

-- Compose cart mutation preconditions: ownership, completion status, and
-- channel scoping. Returns the locked cart if all checks pass.
-- This is a convenience wrapper that combines shop.owned with explicit
-- error messaging for the cart lifecycle policy.
CREATE FUNCTION shop.p03_lock_mutable_cart(t text, who text, rid text) RETURNS public.cart
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    held public.cart;
BEGIN
    -- Acquire row lock and verify ownership (includes completion check)
    held := shop.owned(t, who, rid);

    -- The shop.owned function already rejects completed carts with 409,
    -- but we document the invariant here for clarity.
    -- Additional policy checks can be added here as needed.

    RETURN held;
END;
$$;

-- Check if automatic taxes should be calculated for a region.
-- Returns the automatic_taxes flag from the region record.
-- Implements upstream spec #44 (automatic taxes flag respected).
CREATE FUNCTION shop.p03_region_automatic_taxes(region_id text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT r.automatic_taxes
    FROM public.region r
    WHERE r.id = region_id
      AND r.deleted_at IS NULL
$$;

-- Validate cart completion preconditions by composing the individual
-- validation helpers from p03_sql_validate.sql.
-- Checks: not empty, has shipping if required, shipping profiles match,
-- country present for automatic taxes.
-- Returns void if valid, raises appropriate error otherwise.
-- Implements upstream specs #117-121.
CREATE FUNCTION shop.p03_check_completion_preconditions(held public.cart, t text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    has_items boolean;
    requires_shipping boolean;
    shipping_method_count integer;
    has_unsatisfied_profiles boolean;
    shipping_country text;
    automatic_taxes boolean;
BEGIN
    -- Check for empty cart (spec #117)
    SELECT EXISTS (
        SELECT 1 FROM public.cart_line_item l
        WHERE l.cart_id = held.id
          AND l.deleted_at IS NULL
          AND l.quantity > 0
    ) INTO has_items;

    PERFORM shop.p03_assert_cart_has_items(held.id, CASE WHEN has_items THEN 1 ELSE 0 END);

    -- Check if any items require shipping (spec #119)
    SELECT EXISTS (
        SELECT 1 FROM public.cart_line_item l
        JOIN public.product p ON p.id = l.product_id
        WHERE l.cart_id = held.id
          AND l.deleted_at IS NULL
          AND l.quantity > 0
          AND p.requires_shipping
    ) INTO requires_shipping;

    IF requires_shipping THEN
        -- Check if cart has shipping methods
        SELECT count(*) INTO shipping_method_count
        FROM public.cart_shipping_method m
        WHERE m.cart_id = held.id
          AND m.deleted_at IS NULL;

        PERFORM shop.p03_assert_shipping_for_physical_items(held.id, true, shipping_method_count);

        -- Check shipping profile compatibility (spec #120)
        SELECT EXISTS (
            SELECT 1 FROM public.cart_line_item l
            JOIN public.product p ON p.id = l.product_id
            LEFT JOIN public.cart_shipping_method m ON m.cart_id = held.id AND m.deleted_at IS NULL
            LEFT JOIN public.shipping_option o ON o.id = m.option_id AND o.deleted_at IS NULL
            LEFT JOIN public.shipping_profile sp ON sp.id = o.profile_id AND sp.deleted_at IS NULL
            WHERE l.cart_id = held.id
              AND l.deleted_at IS NULL
              AND l.quantity > 0
              AND p.shipping_profile_id IS NOT NULL
              AND (sp.id IS NULL OR sp.id <> p.shipping_profile_id)
        ) INTO has_unsatisfied_profiles;

        PERFORM shop.p03_assert_shipping_profiles_satisfied(held.id, has_unsatisfied_profiles);
    END IF;

    -- Check for country in shipping address if automatic taxes (spec #115)
    SELECT a.country_code INTO shipping_country
    FROM public.cart_address a
    WHERE a.id = held.shipping_address_id
      AND a.deleted_at IS NULL;

    automatic_taxes := shop.p03_region_automatic_taxes(held.region_id);
    PERFORM shop.p03_assert_shipping_country_for_taxes(held.id, automatic_taxes, shipping_country);
END;
$$;

-- Verify promotion application respects currency matching.
-- Returns true if the promotion currency matches the cart currency or
-- if the promotion has no currency restriction.
-- Implements upstream specs #43, #86 (currency mismatch silently ignored).
CREATE FUNCTION shop.p03_promotion_currency_matches(promo_id text, cart_currency text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT p.currency_code IS NULL OR p.currency_code = cart_currency
    FROM public.promotion p
    WHERE p.id = promo_id
      AND p.deleted_at IS NULL
$$;

-- Check if a customer exists and belongs to the tenant.
-- Used by link_customer to validate the target customer before linking.
CREATE FUNCTION shop.p03_customer_exists_for_tenant(customer_id text, t text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.customer c
        WHERE c.id = customer_id
          AND c.metadata->>'tenant' = t
          AND c.deleted_at IS NULL
    )
$$;

-- Revoke EXECUTE on p03_ functions from PUBLIC to enforce least privilege.
REVOKE EXECUTE ON FUNCTION
    shop.p03_lock_mutable_cart(text, text, text),
    shop.p03_region_automatic_taxes(text),
    shop.p03_check_completion_preconditions(public.cart, text),
    shop.p03_promotion_currency_matches(text, text),
    shop.p03_customer_exists_for_tenant(text, text)
FROM PUBLIC;
