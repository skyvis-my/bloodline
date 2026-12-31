-- Lane p14 store shipping: one eligibility question, one answer.
--
-- shop.delivery_options (native/sql/67_delivery.sql:120) is the only rule that decides whether a
-- store shipping option is valid for a cart: tenant, service-zone geo zone against the cart's
-- destination country/province/city/postal, sales-channel stock locations, fulfillment provider
-- enablement, shipping profile coverage for the cart's lines, price currency and option rules.
-- The listing reaches it through shop.options_list and the selection reaches it through shop.quote, so
-- both are covered, but the rule has no reusable entry point: every new caller that
-- needs "is this option valid for this cart's region and address?" has to rebuild the cart, details,
-- subtotal and pricing-area arguments that shop.options_list (native/sql/67_delivery.sql:370) assembles,
-- and nothing reports a cart whose persisted selection stopped matching its address. The two legacy
-- 'ground' readers (native/admin/orders/21_claim_actions.sql:198, native/admin/orders/
-- 31_return_actions.sql:121) only ask for the synthetic USD tariff and never consult eligibility.
-- These three functions are that entry point, asked against the same rule, so no caller has to guess
-- it and none can end up more permissive than the listing.
--
-- native/install.sh loads native/sql/*.sql before native/admin/*/*.sql and native/grants.sql runs last,
-- granting EXECUTE on the whole shop schema. Not every dependency pre-exists inside this directory
-- pass: see the check_function_bodies guard below. No table, view, materialized view, foreign table or
-- trigger is created here, so native/checks/storage.sql's shop-namespace relation test stays clean.

SET search_path = pg_catalog;

-- shop.pricing_snapshot lives in native/admin/pricing/snapshot.sql, and install.sh loads
-- native/admin/*/*.sql alphabetically, so lane-shipping-store (42nd) runs long before pricing (74th).
-- Deferring the name lookup to first call is the pattern native/admin/lane-workflow-admin/
-- 50_wfquery.sql:44 already uses for the same reason; every other dependency here
-- (shop.delivery_context, shop.delivery_options in 67_delivery.sql, shop.cart_pricing_region in
-- 63_regions.sql, shop.reject in 00_core.sql) is in native/sql/*.sql and already loaded.
SET check_function_bodies = off;

-- The store projection for one explicitly named option, or NULL when the cart's region, address,
-- channel or lines make it ineligible. Arguments are assembled exactly as shop.options_list
-- assembles them, so a listed option always passes and an unlisted one never does. A cart that
-- cannot be priced at all is not selectable either: an unfinished quote is a refusal, not a pass.
CREATE FUNCTION shop.lane_delivery_quote(held public.cart, option_key text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    owned_tenant text := held.metadata->>'tenant';
    details jsonb;
    subtotal numeric;
    priced jsonb;
BEGIN
    IF held.id IS NULL OR owned_tenant IS NULL
       OR option_key IS NULL OR option_key = '' THEN RETURN NULL; END IF;
    details := held.metadata->'details';
    IF jsonb_typeof(details) IS DISTINCT FROM 'object' THEN details := '{}'::jsonb; END IF;
    details := shop.delivery_context(held, details);
    subtotal := (shop.pricing_snapshot(held, details, true)->>'subtotal')::numeric;
    SELECT option INTO priced FROM shop.delivery_options(held, details, subtotal,
        shop.cart_pricing_region(held, details->>'country'), option_key);
    RETURN priced;
EXCEPTION WHEN SQLSTATE 'BC400' OR SQLSTATE 'BC404' THEN
    RETURN NULL;
END;
$$;

-- Tenant-scoped gate for a caller that only has ids. A cart outside the tenant, a deleted cart,
-- an unknown option and an ineligible option all answer false; none of them reaches data.
CREATE FUNCTION shop.lane_delivery_selectable(t text, cart_id text, option_key text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE held public.cart;
BEGIN
    IF t IS NULL OR cart_id IS NULL OR option_key IS NULL THEN RETURN false; END IF;
    SELECT * INTO held FROM public.cart c
    WHERE c.id = cart_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN RETURN false; END IF;
    RETURN shop.lane_delivery_quote(held, option_key) IS NOT NULL;
END;
$$;

-- Report the carts of one tenant whose persisted delivery selection no longer matches their
-- region or address. Read-only, bounded to the tenant, and it never repairs a cart: a stale
-- selection is a decision for the shopper, so this surfaces it instead of dropping it.
CREATE FUNCTION shop.lane_delivery_drift(t text)
RETURNS TABLE(cart_id text, option_key text, priced_amount numeric)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.cart;
    chosen text;
    priced jsonb;
BEGIN
    IF t IS NULL THEN RETURN; END IF;
    FOR held IN
        SELECT c.* FROM public.cart c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND c.completed_at IS NULL
          AND jsonb_typeof(c.metadata->'details') = 'object'
          AND jsonb_typeof(c.metadata->'details'->'option_id') = 'string'
        ORDER BY c.id COLLATE "C"
    LOOP
        chosen := held.metadata->'details'->>'option_id';
        priced := shop.lane_delivery_quote(held, chosen);
        IF priced IS NULL THEN
            cart_id := held.id;
            option_key := chosen;
            priced_amount := NULL;
            RETURN NEXT;
        END IF;
    END LOOP;
END;
$$;

RESET check_function_bodies;
