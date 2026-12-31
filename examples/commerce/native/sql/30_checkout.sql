GRANT UPDATE (product_title, product_description, variant_title)
    ON public.order_line_item TO shop;

CREATE FUNCTION shop.checkout(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    quote jsonb;
    preview jsonb;
    details jsonb;
    version numeric;
    prices jsonb;
    inventory jsonb;
    reserve boolean;
    offer jsonb;
    shipping_id text;
    billing_id text;
    rendered jsonb;
    option_words jsonb;
    rate_words jsonb;
BEGIN
    IF jsonb_typeof(body->'version') IS DISTINCT FROM 'number'
       OR body->>'version' !~ '^[1-9][0-9]{0,19}$' THEN
        PERFORM shop.reject(400);
    END IF;
    version := (body->>'version')::numeric;
    locked_cart := shop.owned(t, who, rid);
    PERFORM p.id FROM public.product p
    WHERE p.metadata->>'tenant' = t AND EXISTS (
        SELECT FROM public.cart_line_item line
        WHERE line.cart_id = rid AND line.deleted_at IS NULL AND line.product_id = p.id
    )
    ORDER BY p.id COLLATE "C" FOR SHARE OF p;
    IF EXISTS (SELECT FROM public.cart_line_item line WHERE line.cart_id=rid AND line.deleted_at IS NULL
               AND NOT shop.channel_allows(line.product_id,locked_cart.sales_channel_id)) THEN
        PERFORM shop.reject(409);
    END IF;
    quote := locked_cart.metadata->'quote';
    details := locked_cart.metadata->'details';
    IF jsonb_typeof(quote) IS DISTINCT FROM 'object' AND shop.system_checkout_version(t,who,rid,false)=version::text THEN
        SELECT pc.metadata->'merchandise' INTO preview
        FROM public.cart_payment_collection l
        JOIN public.payment_collection pc ON pc.id=l.payment_collection_id AND pc.deleted_at IS NULL
        WHERE l.cart_id=rid AND l.deleted_at IS NULL
          AND pc.metadata @> jsonb_build_object('tenant',t,'subject',who,'cart_id',rid,'version',version);
        quote := preview->'quote';
    END IF;
    IF locked_cart.metadata->'version' IS DISTINCT FROM to_jsonb(version)
       OR jsonb_typeof(quote) IS DISTINCT FROM 'object'
       OR (locked_cart.email IS NULL AND shop.system_checkout_version(t,who,rid,false) <> version::text)
       OR quote->>'currency' IS DISTINCT FROM locked_cart.currency_code THEN
        PERFORM shop.reject(412);
    END IF;

    -- Repricing locks affected carts before its price row.
    PERFORM price.id FROM public.price price
    WHERE price.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.cart_line_item l
        CROSS JOIN LATERAL shop.variant_base_price(l.variant_id, locked_cart.currency_code) base
        WHERE l.cart_id = rid AND l.deleted_at IS NULL AND price.id = base.id
    )
    ORDER BY price.id FOR SHARE OF price;

    -- Hold policy fixed through repricing and redemption. An unpromoted cart
    -- only needs to keep concurrent edits from changing its selected offer.
    PERFORM shop.pricing_lock_promotions(t, preview IS NOT NULL OR locked_cart.metadata->>'pricing_promotion' IS NOT NULL
        OR coalesce(locked_cart.metadata #> '{pricing_applied,offers}', '[]'::jsonb) <> '[]'::jsonb);
    PERFORM shop.lock_delivery_policy(t, false);
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('pricing:tax:' || t, 0));
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('pricing:preference:' || t, 0));
    BEGIN
        IF preview IS NOT NULL THEN
            prices := shop.merchandise_prices(locked_cart);
            IF prices IS DISTINCT FROM preview THEN PERFORM shop.reject(412); END IF;
            UPDATE public.cart_line_item l SET unit_price=(prices->'units'->>l.id)::numeric,
                raw_unit_price=shop.raw((prices->'units'->>l.id)::numeric),
                is_tax_inclusive=(prices->>'tax_inclusive')::boolean
            WHERE l.cart_id=rid AND l.deleted_at IS NULL;
            locked_cart.metadata := locked_cart.metadata || jsonb_build_object('quote',quote,
                'pricing_applied',prices->'applied','pricing_line_taxes',prices->'line_taxes',
                'pricing_line_discounts',prices#>'{applied,line_discounts}');
        ELSE
            prices := shop.pricing_snapshot(locked_cart, details);
        END IF;
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        PERFORM shop.reject(412);
    END;
    IF prices->'quote' IS DISTINCT FROM quote
       OR prices->>'promotion_id' IS DISTINCT FROM locked_cart.metadata->>'pricing_promotion'
       OR (locked_cart.metadata ? 'pricing_applied'
           AND prices->'applied' IS DISTINCT FROM locked_cart.metadata->'pricing_applied')
       OR (locked_cart.metadata ? 'pricing_line_taxes'
           AND prices->'line_taxes' IS DISTINCT FROM locked_cart.metadata->'pricing_line_taxes')
       OR EXISTS (
        SELECT FROM public.cart_line_item l WHERE l.cart_id = rid AND l.deleted_at IS NULL
          AND (l.unit_price IS DISTINCT FROM (prices->'units'->>l.id)::numeric
               OR l.is_tax_inclusive IS DISTINCT FROM (prices->>'tax_inclusive')::boolean)
    ) THEN
        PERFORM shop.reject(412);
    END IF;

    PERFORM provider_payment.require_authorized(t, who, rid, version);
    PERFORM shop.place_order_start(t, who, rid);
    FOR offer IN SELECT value FROM jsonb_array_elements(
        coalesce(prices #> '{applied,offers}', jsonb_build_array(prices->'applied')))
    LOOP
        PERFORM shop.pricing_redeem(t, locked_cart.currency_code, offer);
    END LOOP;
    -- Channel-scoped variant orders reserve components at the supplying
    -- warehouse. Unscoped kits and simple products retain direct debits.
    SELECT locked_cart.sales_channel_id IS NOT NULL AND EXISTS (SELECT FROM public.cart_line_item l WHERE l.cart_id = rid
        AND l.deleted_at IS NULL AND l.variant_id <> 'variant_' || l.product_id) INTO reserve;

    -- Use the same destination match as delivery pricing before copying extra address fields.
    -- Keep the admin_address response override reserved for order operations.
    INSERT INTO public.order_address (id, customer_id, company, first_name, last_name,
        address_1, address_2, city, country_code, province, postal_code, phone, metadata)
    SELECT shop.uid('ordaddr_'), locked_cart.customer_id, a.company, a.first_name, a.last_name,
        destination.street, a.address_2, a.city, destination.country,
        coalesce(a.province, destination.province), a.postal_code, a.phone, a.metadata - 'admin_address'
    FROM (VALUES (details->>'country', details->>'address', details->>'province'))
        AS destination(country, street, province)
    LEFT JOIN public.cart_address a ON a.id = locked_cart.shipping_address_id AND a.deleted_at IS NULL
        AND a.country_code = destination.country AND a.address_1 = destination.street
        AND shop.tax_province(a.province) IS NOT DISTINCT FROM destination.province
    WHERE destination.country IS NOT NULL
    RETURNING id INTO shipping_id;

    INSERT INTO public.order_address (id, customer_id, company, first_name, last_name,
        address_1, address_2, city, country_code, province, postal_code, phone, metadata)
    SELECT shop.uid('ordaddr_'), locked_cart.customer_id, a.company, a.first_name, a.last_name,
        a.address_1, a.address_2, a.city, a.country_code, a.province, a.postal_code, a.phone,
        a.metadata - 'admin_address'
    FROM public.cart_address a WHERE a.id = locked_cart.billing_address_id AND a.deleted_at IS NULL
    RETURNING id INTO billing_id;

    -- Freeze the wording the shopper was quoted, keyed by the internal ids the
    -- order read expands. Without it a placed order falls back to the catalog's
    -- default locale, so a locale change could not re-render and an unrelated
    -- update would silently rewrite the names on an immutable order.
    IF quote ? 'delivery_name' THEN
        SELECT jsonb_build_object(shop.pid(t, quote->>'delivery'), jsonb_build_object('name', words->>'name'))
        INTO option_words
        FROM (VALUES (shop.cart_translation(t, 'shipping_option', quote->>'delivery', locked_cart.locale))) AS spoken(words)
        WHERE words->>'name' IS NOT NULL;
    END IF;
    SELECT jsonb_object_agg(rate.id, jsonb_build_object('name', words->>'name'))
    INTO rate_words
    FROM (SELECT DISTINCT value->>'id' AS rate_id FROM jsonb_each(
            CASE WHEN jsonb_typeof(prices->'line_taxes') = 'object'
                 THEN prices->'line_taxes' ELSE '{}'::jsonb END)) AS charged(rate_id)
    JOIN public.tax_rate rate ON rate.id = charged.rate_id
        AND rate.metadata->>'tenant' = t AND rate.deleted_at IS NULL
    CROSS JOIN LATERAL (VALUES (shop.cart_translation(t, 'tax_rate',
        coalesce(rate.metadata->>'external_id', rate.id), locked_cart.locale))) AS spoken(words)
    WHERE words->>'name' IS NOT NULL;
    rendered := jsonb_strip_nulls(jsonb_build_object('shipping_option', option_words, 'tax_rate', rate_words));

    INSERT INTO public."order" (id, region_id, customer_id, sales_channel_id, email, currency_code, locale,
        shipping_address_id, billing_address_id, metadata)
    VALUES (rid, locked_cart.region_id, locked_cart.customer_id, locked_cart.sales_channel_id,
            locked_cart.email, locked_cart.currency_code, locked_cart.locale, shipping_id, billing_id,
            locked_cart.metadata || jsonb_build_object('status', 'placed')
            || CASE WHEN rendered <> '{}'::jsonb THEN jsonb_build_object('order_words', rendered)
               ELSE '{}'::jsonb END);
    INSERT INTO public.order_cart (id, order_id, cart_id)
    VALUES (shop.uid('orcart_'), rid, rid);
    INSERT INTO public.order_payment_collection (id, order_id, payment_collection_id)
    SELECT shop.uid('orpcol_'), rid, collection.id
    FROM public.cart_payment_collection link
    JOIN public.payment_collection collection ON collection.id = link.payment_collection_id
    WHERE link.cart_id = rid AND link.deleted_at IS NULL AND collection.deleted_at IS NULL
      AND collection.metadata @> jsonb_build_object('tenant', t, 'subject', who, 'cart_id', rid, 'version', version)
      AND collection.currency_code = locked_cart.currency_code
      AND collection.amount * 100 = (quote->>'total')::numeric;

    PERFORM shop.order_items(rid);

    -- The line snapshot copies the cart's untranslated strings, so render the
    -- placed locale onto the order's own rows. The line's own title keeps the
    -- label the shopper added; prices, quantities and taxes stay as quoted.
    -- PostgreSQL cannot see the UPDATE target from a FROM-clause ON, so the wording
    -- is resolved per line in a subquery and applied by id.
    UPDATE public.order_line_item AS line
    SET product_title = spoken.product_title,
        product_description = spoken.product_description,
        variant_title = spoken.variant_title
    FROM (
        SELECT li.id AS line_id,
            coalesce(pw.words->>'title', li.product_title, p.title) AS product_title,
            coalesce(pw.words->>'description', li.product_description, p.description) AS product_description,
            coalesce(vw.words->>'title', li.variant_title, li.title) AS variant_title
        FROM public.order_item AS item
        JOIN public.order_line_item li ON li.id = item.item_id AND li.deleted_at IS NULL
        JOIN public.product p ON p.id = li.product_id
            AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        CROSS JOIN LATERAL (VALUES (shop.cart_translation(t, 'product',
            coalesce(p.metadata->>'external_id', p.id), locked_cart.locale))) AS pw(words)
        LEFT JOIN public.product_variant v ON v.id = li.variant_id AND v.product_id = p.id
            AND v.deleted_at IS NULL
        CROSS JOIN LATERAL (VALUES (shop.cart_translation(t, 'product_variant',
            coalesce(v.metadata->>'external_id', v.id), locked_cart.locale))) AS vw(words)
        WHERE item.order_id = rid AND item.version = 1
    ) AS spoken
    WHERE line.id = spoken.line_id;

    inventory := shop.allocate_cart_stock(t, rid, locked_cart.sales_channel_id, reserve);
    UPDATE public."order" SET metadata = metadata || jsonb_build_object('checkout_inventory', inventory)
        || CASE WHEN reserve THEN '{"stock_reserved":true}'::jsonb ELSE '{}'::jsonb END
    WHERE id = rid;
    UPDATE public.cart
    SET completed_at = now(), updated_at = now(),
        metadata = locked_cart.metadata || jsonb_build_object('version', version + 1)
    WHERE id = rid;
    PERFORM shop.place_order_record(t, rid, 'stock', 'confirmed', rid);
    PERFORM shop.place_order_record(t, rid, 'order', 'confirmed', rid);
    PERFORM shop.event(t, who, rid, 'order.placed');
    RETURN jsonb_build_object('decision', 'applied');
END;
$$;
