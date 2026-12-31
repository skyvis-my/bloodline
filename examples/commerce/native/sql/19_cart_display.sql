CREATE FUNCTION shop.cart_translation(t text, kind text, external_id text, locale_tag text) RETURNS jsonb
LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT tr.translations FROM public.translation tr
    WHERE tr.reference = kind AND tr.reference_id = shop.pid(t, external_id)
      AND tr.locale_code = lower(split_part(locale_tag COLLATE "C", '-', 1)) ||
          upper(substr(locale_tag COLLATE "C", length(split_part(locale_tag, '-', 1)) + 1))
      AND tr.deleted_at IS NULL
$$;

CREATE FUNCTION shop.cart_line_display(held public.cart, line public.cart_line_item, item public.product) RETURNS jsonb
LANGUAGE plpgsql STABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    product_words jsonb := shop.cart_translation(t, 'product', coalesce(item.metadata->>'external_id', item.id), held.locale);
    variant_words jsonb;
    tax_lines jsonb;
    tax_key text;
    rate_bps numeric;
BEGIN
    SELECT shop.cart_translation(t, 'product_variant', coalesce(v.metadata->>'external_id', v.id), held.locale)
    INTO variant_words FROM public.product_variant v
    WHERE v.id = line.variant_id AND v.product_id = item.id;

    IF jsonb_typeof(held.metadata->'quote') = 'object' THEN
        tax_key := held.metadata->'pricing_line_taxes'->line.id->>'id';
        rate_bps := (held.metadata->'pricing_line_taxes'->line.id->>'rate')::numeric;
    ELSIF held.shipping_address_id IS NOT NULL AND NOT EXISTS (
        SELECT FROM shop.store_regions(t) region WHERE region.id = held.region_id AND NOT region.automatic_taxes
    ) THEN
        SELECT selected.id, selected.rate INTO tax_key, rate_bps
        FROM public.cart_address address
        CROSS JOIN LATERAL shop.pricing_tax_line_rate(t, address.country_code,
            shop.tax_province(address.province), item.id) selected
        WHERE address.id = held.shipping_address_id AND address.deleted_at IS NULL;
    END IF;
    IF tax_key IS NOT NULL THEN
        SELECT jsonb_build_array(jsonb_build_object(
            'id', 'caltax_' || line.id, 'data', saved.data, 'metadata', NULL, 'provider_id', coalesce(saved.provider_id, 'system'),
            'rate', rate_bps / 100, 'code', r.code, 'description',
            coalesce(shop.cart_translation(t, 'tax_rate', coalesce(r.metadata->>'external_id', r.id), held.locale)->>'name', r.name)))
        INTO tax_lines FROM public.tax_rate r
        LEFT JOIN public.cart_line_item_tax_line saved ON saved.item_id = line.id
            AND saved.id = 'caltax_' || line.id AND saved.tax_rate_id = r.id AND saved.deleted_at IS NULL
            AND saved.metadata->'cart_version' = held.metadata->'version' AND saved.rate = (rate_bps / 100)::real
        WHERE r.id = tax_key AND r.metadata->>'tenant' = t;
    END IF;

    RETURN jsonb_build_object(
        'created_at', line.created_at, 'updated_at', line.updated_at,
        'title', coalesce(product_words->>'title', line.product_title, item.title),
        'variant_sku', line.variant_sku, 'variant_barcode', line.variant_barcode,
        'product_handle', shop.pricing_rules_external(t, item.handle),
        'product_subtitle', item.subtitle, 'thumbnail', item.thumbnail,
        'product_collection', (SELECT c.title FROM public.product_collection c
            WHERE c.id = item.collection_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL),
        'product_type_id', item.type_id, 'product_type', (SELECT y.value FROM public.product_type y
            WHERE y.id = item.type_id AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL),
        'requires_shipping', EXISTS (SELECT FROM public.product_shipping_profile profile
            WHERE profile.product_id = item.id AND profile.deleted_at IS NULL),
        'product', jsonb_build_object('id', item.metadata->>'external_id',
            'collection_id', item.collection_id, 'type_id', item.type_id,
            'categories', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name) ORDER BY c.id)
                FROM public.product_category_product link
                JOIN shop.visible_categories(t) c ON c.id = link.product_category_id
                WHERE link.product_id = item.id), '[]'::jsonb),
            'tags', coalesce((SELECT jsonb_agg(jsonb_build_object('id', g.id, 'value', g.value) ORDER BY g.id)
                FROM public.product_tags link JOIN public.product_tag g ON g.id = link.product_tag_id
                WHERE link.product_id = item.id AND g.deleted_at IS NULL AND g.metadata->>'tenant' = t), '[]'::jsonb)),
        'product_title', coalesce(product_words->>'title', line.product_title, item.title),
        'product_description', coalesce(product_words->>'description', line.product_description, item.description),
        'variant_title', coalesce(variant_words->>'title', line.variant_title, line.title),
        'tax_lines', coalesce(tax_lines, '[]'::jsonb));
END;
$$;

CREATE FUNCTION shop.cart_shipping_documents(held public.cart, merchandise numeric) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    details jsonb := held.metadata->'details';
    choice text := details->>'option_id';
    quote jsonb := held.metadata->'quote';
    method jsonb;
    methods jsonb := '[]';
    selection record;
    offer jsonb;
BEGIN
    IF held.metadata ? 'delivery_choices' AND jsonb_typeof(quote) IS DISTINCT FROM 'object' THEN
        FOR selection IN SELECT key, value FROM jsonb_each(held.metadata->'delivery_choices') ORDER BY key LOOP
            SELECT priced.option INTO method FROM shop.delivery_options(held, details, merchandise,
                shop.cart_pricing_region(held, details->>'country'), selection.value->>'option_id') priced
            JOIN public.shipping_option o ON o.id = shop.pid(t, priced.option->>'id')
            WHERE o.shipping_profile_id = selection.key AND o.price_type = 'calculated';
            CONTINUE WHEN NOT FOUND;
            offer := shop.cart_promotion_preview(held, method);
            methods := methods || jsonb_build_object(
                'shipping_option_id', method->>'id', 'amount', method->'amount',
                'name', coalesce(shop.cart_translation(t, 'shipping_option', method->>'id', held.locale)->>'name',
                    method->>'name'),
                'is_tax_inclusive', method->'is_tax_inclusive', 'data', selection.value->'data',
                'adjustments', CASE WHEN offer IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(
                    jsonb_build_object('code',offer->>'code','amount',offer->'shipping_discount')) END);
        END LOOP;
        RETURN methods;
    END IF;
    IF choice IS NULL OR merchandise IS NULL THEN RETURN '[]'::jsonb; END IF;
    IF quote->>'delivery' = choice THEN
        method := jsonb_build_object('name', quote->>'delivery_name', 'amount', quote->'shipping');
    ELSE
        -- Line edits invalidate the checkout quote. Display the current rate
        -- without issuing a new quote or retaining an ineligible option.
        SELECT option INTO method FROM shop.delivery_options(held, details, merchandise,
            shop.cart_pricing_region(held, details->>'country'), choice);
    END IF;
    IF method->>'name' IS NULL THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(jsonb_build_object('shipping_option_id', choice, 'amount', method->'amount',
        'id', 'casm_' || held.id,
        'data', coalesce((SELECT picked.value->'data'
            FROM jsonb_each(coalesce(held.metadata->'delivery_choices','{}'::jsonb)) AS picked(key,value)
            WHERE picked.value->>'option_id' = choice LIMIT 1), '{}'::jsonb),
        'is_tax_inclusive', coalesce((SELECT pref.is_tax_inclusive FROM public.price_preference pref
            WHERE pref.attribute = shop.pid(t,'currency_code') AND lower(pref.value) = held.currency_code
              AND pref.deleted_at IS NULL ORDER BY pref.id LIMIT 1), false),
        'name', coalesce(shop.cart_translation(t, 'shipping_option', choice, held.locale)->>'name', method->>'name')));
END;
$$;

-- Before shipping or a committed quote, derive Store merchandise totals from
-- the same unit prices, adjustments and applicable tax rates as the line view.
GRANT SELECT (cart_id,id,amount,reference,reference_id,deleted_at) ON public.credit_line TO shop;
CREATE FUNCTION shop.cart_merchandise_totals(cart jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
    WITH inputs AS (
        SELECT item,n,(item->>'subtotal')::numeric AS gross,
            (item->>'discount_total')::numeric AS discount,
            (item->>'is_tax_inclusive')::boolean AS inclusive,
            coalesce((item#>>'{tax_lines,0,rate}')::numeric,0) AS rate
        FROM jsonb_array_elements(cart->'items') WITH ORDINALITY lines(item,n)
    ), amounts AS (
        SELECT *,gross-discount AS net,
            trim_scale(rate / CASE WHEN inclusive THEN 100+rate ELSE 100 END) AS tax_factor
        FROM inputs
    ), priced AS (
        SELECT *,net*tax_factor AS tax,gross*tax_factor AS original_tax,
            CASE WHEN inclusive THEN net ELSE net*(1+tax_factor) END AS total,
            CASE WHEN inclusive THEN gross ELSE gross*(1+tax_factor) END AS original_total
        FROM amounts
    ), summary AS (
        SELECT coalesce(jsonb_agg(item || jsonb_build_object('subtotal',original_total-original_tax,
            'tax_total',tax,'total',total,'original_subtotal',original_total-original_tax,
            'original_tax_total',original_tax,'original_total',original_total) ORDER BY n),'[]') AS items,
            coalesce(sum(tax),0) AS tax,coalesce(sum(total),0) AS total,
            coalesce(sum(original_tax),0) AS original_tax,coalesce(sum(original_total),0) AS original_total
        FROM priced
    ), credits AS (
        SELECT coalesce(sum(amount*100),0) AS credit,coalesce(jsonb_agg(jsonb_build_object(
            'id',id,'amount',amount*100,'reference',reference,'reference_id',reference_id) ORDER BY id),'[]') AS rows
        FROM public.credit_line WHERE cart_id=cart->>'id' AND deleted_at IS NULL
    )
    SELECT cart || jsonb_build_object('items',items,'credit_lines',rows,
        'credit_line_total',credit,'credit_line_subtotal',credit,'credit_line_tax_total',0,
        'discount_subtotal',original_total-total-(original_tax-tax),'discount_tax_total',original_tax-tax,
        'item_subtotal',original_total-original_tax,'item_tax_total',tax,'item_total',total,
        'original_item_subtotal',original_total-original_tax,'original_item_tax_total',original_tax,
        'original_item_total',original_total,'original_tax_total',original_tax,'original_total',original_total,
        'original_shipping_subtotal',0,'original_shipping_tax_total',0,'original_shipping_total',0,
        'shipping_subtotal',0,'shipping_tax_total',0,'subtotal',original_total-original_tax,
        'tax_total',tax,'total',trim_scale(greatest(total-credit,0)))
    FROM summary CROSS JOIN credits
$$;
