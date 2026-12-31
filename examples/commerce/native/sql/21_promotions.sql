-- The preview uses checkout's merchandise prices without reserving a payment
-- or requiring an address. A shipping preview prices only its selected method.
CREATE FUNCTION shop.cart_preview_details(held public.cart) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT (coalesce(nullif(held.metadata->'details', 'null'::jsonb), '{}'::jsonb) - 'coupon')
        || jsonb_build_object('coupons', coalesce(held.metadata#>'{details,coupons}', '[]'::jsonb))
$$;

CREATE FUNCTION shop.cart_promotion_preview(held public.cart, shipping_method jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.pricing_snapshot(held, shop.cart_preview_details(held), false, true, shipping_method);
END;
$$;

CREATE FUNCTION shop.cart_promotion_adjustments(t text, line_key text, applied jsonb, included_rate numeric) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', 'caliadj_' || line_key || '_' || coalesce(entry->>'promotion_id', entry->>'code'),
        'code', entry->>'code', 'is_tax_inclusive', entry->'is_tax_inclusive',
        -- Percentage savings include the item's tax. Report the adjustment
        -- before tax when the promotion itself is tax exclusive.
        'amount', CASE WHEN included_rate > 0 AND entry->>'method_type' = 'percentage'
            AND entry->>'is_tax_inclusive' = 'false'
            THEN (entry->'line_discounts'->>line_key)::numeric * 100 / (100 + included_rate)
            ELSE coalesce((entry->'adjustments'->>line_key)::numeric, (entry->'line_discounts'->>line_key)::numeric) END,
        'promotion_id', shop.pricing_rules_external(t, entry->>'promotion_id'))) ORDER BY position), '[]'::jsonb)
    FROM jsonb_array_elements(coalesce(applied->'offers', jsonb_build_array(applied)))
         WITH ORDINALITY AS offers(entry, position)
    WHERE (entry->'line_discounts'->>line_key)::numeric > 0);
END;
$$;

CREATE FUNCTION shop.cart_change_promotion_codes(t text, who text, rid text, change text, raw jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    requested jsonb := shop.pricing_coupon_codes(jsonb_build_object('coupons', raw));
    held public.cart;
    saved jsonb;
    details jsonb;
    next_codes jsonb;
    invalid_code text;
BEGIN
    held := shop.owned(t, who, rid);
    details := coalesce(nullif(held.metadata->'details', 'null'::jsonb), '{}'::jsonb);
    IF change <> 'remove' THEN
        SELECT code INTO invalid_code FROM jsonb_array_elements_text(requested) WITH ORDINALITY AS r(code, position)
        WHERE code <> 'SAVE10' AND NOT EXISTS (
            SELECT FROM public.promotion p WHERE p.code = t || ':' || r.code
              AND p.metadata #>> '{_bloodline,tenant}' = t AND p.deleted_at IS NULL
              AND p.status = 'active' AND NOT p.is_automatic
        )
        ORDER BY position LIMIT 1;
        IF FOUND THEN RAISE SQLSTATE 'BC446' USING MESSAGE = invalid_code; END IF;
        IF held.email IS NULL AND held.customer_id IS NULL AND EXISTS (
            SELECT FROM jsonb_array_elements_text(requested) r(code)
            JOIN public.promotion p ON p.code = t || ':' || r.code AND p.deleted_at IS NULL
            JOIN public.promotion_campaign_budget b ON b.campaign_id = p.campaign_id AND b.deleted_at IS NULL
            WHERE p.metadata#>>'{_bloodline,tenant}' = t AND b.attribute = 'customer_email'
              AND b.type IN ('use_by_attribute','spend_by_attribute')
        ) THEN RAISE SQLSTATE 'BC452'; END IF;
    END IF;
    saved := coalesce(details->'coupons', CASE WHEN details->>'coupon' <> ''
        THEN jsonb_build_array(details->'coupon') ELSE '[]'::jsonb END);
    CASE change
        WHEN 'replace' THEN next_codes := requested;
        WHEN 'add' THEN
            SELECT saved || coalesce(jsonb_agg(code ORDER BY position), '[]'::jsonb) INTO next_codes
            FROM jsonb_array_elements_text(requested) WITH ORDINALITY AS r(code, position) WHERE NOT saved ? code;
        WHEN 'remove' THEN
            SELECT coalesce(jsonb_agg(code ORDER BY position), '[]'::jsonb) INTO next_codes
            FROM jsonb_array_elements_text(saved) WITH ORDINALITY AS s(code, position) WHERE NOT requested ? code;
        ELSE PERFORM shop.reject(400);
    END CASE;
    IF jsonb_array_length(next_codes) > 16 THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(held.metadata->'quote') IS DISTINCT FROM 'object' THEN
        PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
        UPDATE public.cart SET metadata = held.metadata || jsonb_build_object(
            'details', (details - 'coupon') || jsonb_build_object('coupons', next_codes),
            'version', (held.metadata->>'version')::bigint + 1),
            updated_at = statement_timestamp() WHERE id = held.id;
        IF EXISTS (SELECT FROM public.cart_payment_collection l
            JOIN public.payment_collection pc ON pc.id = l.payment_collection_id AND pc.deleted_at IS NULL
            JOIN public.payment_session s ON s.payment_collection_id = pc.id AND s.deleted_at IS NULL
            WHERE l.cart_id = rid AND l.deleted_at IS NULL AND pc.metadata->'version' = held.metadata->'version'
              AND pc.metadata->>'tenant' = t AND pc.metadata->>'subject' = who
              AND s.provider_id = 'pp_system_default' AND s.status = 'pending')
           AND shop.collection_basis(shop.owned(t,who,rid)) IS NOT NULL THEN
            RETURN jsonb_insert(shop.cart_get(t,who,rid,'{}'), '{cart,payment_collection}',
                shop.collection(t,who,'',jsonb_build_object('cart_id',rid))->'payment_collection');
        END IF;
        RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
    END IF;
    -- Reprice the entire selection in one transaction. A failed offer must
    -- leave both the cart version and the previous quote untouched.
    RETURN shop.quote(t, who, rid, (details - 'coupon') || jsonb_build_object('coupons', next_codes));
END;
$$;

CREATE FUNCTION shop.cart_promotion_rows(t text, applied jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', entry->>'code',
        'application_method', CASE WHEN entry ? 'method_value' THEN jsonb_build_object(
            'value', entry->'method_value', 'type', entry->'method_type',
            'currency_code', entry->'method_currency') END,
        'is_automatic', entry->'is_automatic',
        'is_tax_inclusive', entry->'is_tax_inclusive',
        'id', shop.pricing_rules_external(t, entry->>'promotion_id'))) ORDER BY position), '[]'::jsonb)
    FROM jsonb_array_elements(coalesce(applied->'offers', jsonb_build_array(applied)))
         WITH ORDINALITY AS offers(entry, position)
    WHERE (entry->>'discount')::numeric > 0 AND entry->>'code' <> '');
END;
$$;

-- Checkout without write evidence may explain a stale promotion but cannot
-- redeem it. The committing path rechecks pricing under its policy locks.
CREATE FUNCTION shop.inactive_cart_campaign(t text, who text, rid text) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce((
        SELECT codes.code FROM public.cart held
        CROSS JOIN LATERAL jsonb_array_elements_text(held.metadata#>'{details,coupons}')
            WITH ORDINALITY AS codes(code, position)
        JOIN public.promotion p ON p.code = t || ':' || codes.code AND p.deleted_at IS NULL
            AND p.metadata#>>'{_bloodline,tenant}' = t
        JOIN public.promotion_campaign c ON c.id = p.campaign_id AND starts_with(c.campaign_identifier, t || ':')
        WHERE held.id = rid AND shop.cart_access(held,t,who) AND held.completed_at IS NULL
          AND (c.ends_at <= statement_timestamp() OR c.starts_at > statement_timestamp() OR c.deleted_at IS NOT NULL)
        ORDER BY codes.position LIMIT 1
    ),'')
$$;
