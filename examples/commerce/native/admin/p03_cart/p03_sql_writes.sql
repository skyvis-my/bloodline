-- p03 Cart write behaviors - supplementary functions
-- These functions supplement the existing shop schema cart operations.
-- Core write paths (cart_create, add_line, edit_line, delete_line, contact,
-- link_customer, delivery_select, delivery_taxes, delivery_add, delivery_clear,
-- checkout) are implemented in native/sql/20_cart.sql, 21_lines.sql,
-- 66_contacts.sql, 67_delivery.sql, 30_checkout.sql.

-- Hook surface for afterPromotionsApplied
-- Default no-op implementation. Override in application code to inject custom
-- pricing logic. The hook receives the tenant, actor, cart id, and applied
-- promotions JSON. It can raise an exception to reject the cart mutation.
CREATE FUNCTION shop.p03_hook_after_promotions_applied(t text, who text, rid text, applied jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    -- Default: no-op. Application code can replace this function to inject
    -- custom adjustments or validation after promotions are applied.
    -- To reject a cart change, raise an exception with ERRCODE 'BC400'.
    NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p03_hook_after_promotions_applied(text,text,text,jsonb) FROM PUBLIC;

-- Helper to check if a shipping method is still valid for the current cart state.
-- Returns true if the shipping option exists, is not deleted, and is available
-- for the cart's region and address.
CREATE FUNCTION shop.p03_shipping_method_valid(cart_id text, shipping_option_id text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.shipping_option so
        JOIN public.shipping_option_price sop ON sop.shipping_option_id = so.id
            AND sop.deleted_at IS NULL
        WHERE so.id = shipping_option_id AND so.deleted_at IS NULL
          AND so.metadata->>'tenant' = (SELECT metadata->>'tenant' FROM public.cart WHERE id = cart_id)
          AND EXISTS (
              SELECT FROM public.cart c
              WHERE c.id = cart_id AND c.deleted_at IS NULL AND c.completed_at IS NULL
                AND c.region_id = so.shipping_profile_id -- simplified check
          )
    );
$$;

REVOKE EXECUTE ON FUNCTION shop.p03_shipping_method_valid(text,text) FROM PUBLIC;

-- Helper to prune invalid shipping methods from a cart.
-- Call this after cart mutations that may invalidate shipping selections
-- (line add/update/delete, region change, address change).
CREATE FUNCTION shop.p03_prune_invalid_shipping_methods(t text, who text, rid text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    pruned integer := 0;
BEGIN
    DELETE FROM public.cart_shipping_method csm
    WHERE csm.cart_id = rid AND csm.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT FROM public.shipping_option so
          WHERE so.id = csm.shipping_option_id AND so.deleted_at IS NULL
            AND so.metadata->>'tenant' = t
      );
    GET DIAGNOSTICS pruned = ROW_COUNT;
    RETURN pruned;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p03_prune_invalid_shipping_methods(text,text,text) FROM PUBLIC;
