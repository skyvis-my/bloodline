-- p03: Store cart validation helpers and error contract verification.
-- These functions supplement the existing shop.* validation in 20_cart.sql,
-- 21_lines.sql, 66_contacts.sql and 67_delivery.sql by providing explicit
-- checks for Medusa-parity error messages and envelopes.

-- Validate that a sales channel is associated with the current publishable key
-- scope. Returns the channel id if valid, otherwise raises BC400 with the
-- Medusa-standard error message.
CREATE FUNCTION shop.p03_validate_channel_scope(
    t text, channel_key text, handle text
) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    channel_id text;
BEGIN
    IF handle IS NULL AND channel_key IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT c.id INTO channel_id FROM public.sales_channel c
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND NOT c.is_disabled
      AND (handle IS NULL OR nullif(current_setting('shop.channels', true), '')::jsonb ? c.id)
      AND (channel_key IS NULL OR coalesce(c.metadata->>'external_id', c.id) = channel_key)
    ORDER BY c.id LIMIT 1;

    IF NOT FOUND THEN
        IF handle IS NULL AND channel_key IS NOT NULL THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Sales channel ID in payload ' || left(channel_key, 64) ||
                ' is not associated with the Publishable API Key in the header.');
        ELSE
            PERFORM shop.reject(CASE WHEN handle IS NULL THEN 404 ELSE 400 END);
        END IF;
    END IF;

    RETURN channel_id;
END;
$$;

-- Validate cart currency matches region currency. Raises BC400 with the
-- Medusa-standard message when they differ.
CREATE FUNCTION shop.p03_validate_currency_region(
    currency_code text, region_currency text
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF currency_code IS NOT NULL AND region_currency IS NOT NULL
       AND currency_code <> region_currency THEN
        PERFORM shop.api_error(400, 'invalid_data',
            format('Currency code %s does not match the region''s currency code %s',
                left(currency_code, 16), region_currency));
    END IF;
END;
$$;

-- Validate shipping address country is within the region's countries.
-- Raises BC400 with the Medusa-standard message when the country is invalid.
CREATE FUNCTION shop.p03_validate_country_in_region(
    country_code text, region_name text, region_countries text[]
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF country_code IS NOT NULL AND region_countries IS NOT NULL
       AND cardinality(region_countries) > 0
       AND lower(country_code) <> ALL(region_countries) THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Country with code ' || lower(country_code) ||
            ' is not within region ' || region_name);
    END IF;
END;
$$;

-- Validate that a cart is not completed before allowing mutations.
-- Raises BC409 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_cart_not_completed(
    cart_id text, completed_at timestamptz
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF completed_at IS NOT NULL THEN
        PERFORM shop.api_error(409, 'not_allowed',
            'Cart ' || cart_id || ' is already completed.');
    END IF;
END;
$$;

-- Validate that a cart has items before completion.
-- Raises BC400 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_cart_has_items(
    cart_id text, item_count integer
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF item_count = 0 THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'Cannot complete a cart with no items');
    END IF;
END;
$$;

-- Validate that a cart's shipping address has a country code when automatic
-- taxes are enabled. Raises BC400 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_shipping_country_for_taxes(
    cart_id text, automatic_taxes boolean, country_code text
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF automatic_taxes AND country_code IS NULL THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'Cannot complete a cart whose shipping address has no country, as it''s required to calculate taxes');
    END IF;
END;
$$;

-- Validate that all cart items requiring shipping have at least one shipping
-- method selected. Raises BC400 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_shipping_for_physical_items(
    cart_id text, has_physical_items boolean, shipping_method_count integer
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF has_physical_items AND shipping_method_count = 0 THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'No shipping method selected but the cart contains items that require shipping.');
    END IF;
END;
$$;

-- Validate that shipping methods cover all shipping profiles required by cart
-- items. Raises BC400 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_shipping_profiles_satisfied(
    cart_id text, unsatisfied_profiles boolean
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF unsatisfied_profiles THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'The cart items require shipping profiles that are not satisfied by the current shipping methods');
    END IF;
END;
$$;

-- Validate promotion code format and existence. Raises BC400 with the
-- Medusa-standard message when the code is invalid.
CREATE FUNCTION shop.p03_validate_promotion_code(
    code text, exists_flag boolean
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT exists_flag THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The promotion code ' || code || ' is invalid');
    END IF;
END;
$$;

-- Validate that a variant has a price in the cart's context. Raises BC400
-- with the Medusa-standard message when no price is found.
CREATE FUNCTION shop.p03_assert_variant_has_price(
    variant_id text, has_price boolean
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT has_price THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Variants with IDs ' || variant_id || ' do not have a price');
    END IF;
END;
$$;

-- Validate that a shipping option has a price in the cart's currency.
-- Raises BC400 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_shipping_option_has_price(
    option_id text, has_price boolean
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT has_price THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Shipping options with IDs ' || option_id || ' do not have a price');
    END IF;
END;
$$;

-- Validate that a shipping option is valid for the cart (exists, not deleted,
-- matches region/profile). Raises BC400 with the Medusa-standard message.
CREATE FUNCTION shop.p03_assert_shipping_option_valid(
    option_id text, is_valid boolean
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT is_valid THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Shipping Options are invalid for cart.');
    END IF;
END;
$$;

-- Validate line item ownership: the line must belong to the specified cart.
-- This is used for DELETE /store/carts/:id/line-items/:line_id to prevent
-- cross-cart deletion. Returns the line if valid, otherwise raises BC404.
CREATE FUNCTION shop.p03_validate_line_ownership(
    cart_id text, line_id text, t text, who text
) RETURNS public.cart_line_item
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    line public.cart_line_item;
BEGIN
    SELECT l.* INTO line FROM public.cart_line_item l
    JOIN public.cart c ON c.id = l.cart_id
    WHERE l.id = line_id AND l.cart_id = cart_id
      AND l.deleted_at IS NULL AND c.deleted_at IS NULL
      AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = who;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN line;
END;
$$;

-- Validate customer authentication for cart customer transfer endpoint.
-- The actor must be a verified customer (not staff/admin). Raises BC401
-- when the actor is not a customer.
CREATE FUNCTION shop.p03_assert_customer_auth(
    actor_type text
) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF actor_type <> 'customer' THEN
        PERFORM shop.reject(401);
    END IF;
END;
$$;

-- Validate cart existence and return it. Raises BC404 with the
-- Medusa-standard message when not found.
CREATE FUNCTION shop.p03_get_cart_or_reject(
    cart_id text
) RETURNS public.cart
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    cart public.cart;
BEGIN
    SELECT * INTO cart FROM public.cart
    WHERE id = cart_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.api_error(404, 'not_found',
            'Cart id not found: ' || cart_id);
    END IF;

    RETURN cart;
END;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
