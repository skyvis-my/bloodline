CREATE FUNCTION shop.order_payment(placed public."order") RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN EXISTS (
        SELECT FROM public.order_payment_collection link
        JOIN public.payment_collection p ON p.id = link.payment_collection_id AND p.deleted_at IS NULL
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
          AND p.metadata->>'tenant' = placed.metadata->>'tenant'
          AND p.metadata->>'subject' = coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject')
          AND (p.authorized_amount IS NOT NULL
               OR p.status IN ('authorized', 'partially_captured', 'completed'))
    ) THEN 'authorized' ELSE 'pending' END;
$$;

CREATE FUNCTION shop.order_document(placed public."order", admin_view boolean) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', placed.id, 'status', placed.metadata->>'status',
        'payment', shop.order_payment(placed), 'currency', placed.currency_code,
        'region_id', (SELECT coalesce(r.metadata->>'external_id', r.id)
                      FROM public.region r WHERE r.id = placed.region_id),
        'quote', placed.metadata->'quote', 'items', lines.items, 'fulfillment_status', lines.fulfillment_status
    ) || shop.checkout_totals(placed.metadata->'quote', 0) || CASE WHEN admin_view THEN
        jsonb_build_object('subject', placed.metadata->>'subject', 'lines', lines.items)
    ELSE
        jsonb_build_object('currency_code', placed.currency_code)
    END
    FROM LATERAL (
        SELECT coalesce(jsonb_agg(
            jsonb_build_object(
                'id', l.id, 'product_id', p.metadata->>'external_id', 'title', l.title,
                'quantity', trim_scale(i.quantity),
                'unit_price', trim_scale(coalesce(i.unit_price, l.unit_price) * 100)
            ) || CASE WHEN admin_view THEN jsonb_build_object(
                'title', coalesce(words.product_words->>'title', l.title),
                'product_title', coalesce(words.product_words->>'title', l.product_title, p.title),
                'product_description', coalesce(words.product_words->>'description',
                    l.product_description, p.description),
                'tax_lines', words.tax_lines
            ) ELSE '{}'::jsonb END
            || CASE WHEN admin_view THEN jsonb_build_object('detail', jsonb_build_object(
                'quantity', trim_scale(i.quantity),
                'fulfilled_quantity', trim_scale(i.fulfilled_quantity),
                'shipped_quantity', trim_scale(i.shipped_quantity),
                'delivered_quantity', trim_scale(i.delivered_quantity)
            )) ELSE '{}'::jsonb END
            || CASE WHEN l.variant_id <> 'variant_' || l.product_id THEN
                jsonb_build_object('variant_id', l.variant_id, 'subtitle', coalesce(l.subtitle,l.variant_title),
                    'variant_title', CASE WHEN admin_view THEN coalesce(words.variant_words->>'title', l.variant_title)
                    ELSE l.variant_title END, 'variant_sku', l.variant_sku)
            ELSE '{}'::jsonb END
            || CASE WHEN coalesce(l.metadata, '{}'::jsonb) <> '{}'::jsonb THEN
                jsonb_build_object('metadata', l.metadata)
            ELSE '{}'::jsonb END
            ORDER BY p.metadata->>'external_id', l.variant_id, l.id
        ), '[]'::jsonb) AS items,
        CASE WHEN bool_and(i.delivered_quantity >= i.quantity) THEN 'delivered'
             WHEN bool_or(i.delivered_quantity > 0) THEN 'partially_delivered'
             WHEN bool_and(i.shipped_quantity >= i.quantity) THEN 'shipped'
             WHEN bool_or(i.shipped_quantity > 0) THEN 'partially_shipped'
             WHEN bool_and(i.fulfilled_quantity >= i.quantity) THEN 'fulfilled'
             WHEN bool_or(i.fulfilled_quantity > 0) THEN 'partially_fulfilled'
             ELSE 'not_fulfilled' END AS fulfillment_status
        FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        LEFT JOIN public.product p ON p.id = l.product_id
            AND p.metadata->>'tenant' = placed.metadata->>'tenant'
        -- Translations resolve against the locale the order carries, through the
        -- same tenant-scoped lookup the cart line view uses, so a missing row or
        -- a NULL locale leaves the placed snapshot on the wire.
        LEFT JOIN LATERAL (
            SELECT shop.cart_translation(placed.metadata->>'tenant', 'product',
                       coalesce(p.metadata->>'external_id', l.product_id), placed.locale) AS product_words,
                   shop.cart_translation(placed.metadata->>'tenant', 'product_variant',
                       coalesce((SELECT v.metadata->>'external_id' FROM public.product_variant v
                           WHERE v.id = l.variant_id AND v.product_id = l.product_id), l.variant_id),
                       placed.locale) AS variant_words,
                   -- The stored charge names no tax rate, so the line's tax wording follows
                   -- the rate its quote was priced with. pricing_line_taxes stays keyed by the
                   -- cart line id the order line is cut from and holds the rate in basis points.
                   coalesce((SELECT jsonb_agg(jsonb_build_object(
                           'id', 'tax_' || l.id, 'code', r.code,
                           'rate', trim_scale((quoted.value ->> 'rate')::numeric / 100),
                           'description', coalesce(shop.cart_translation(placed.metadata ->> 'tenant', 'tax_rate',
                               coalesce(r.metadata ->> 'external_id', r.id), placed.locale) ->> 'name',
                               placed.metadata #>> ARRAY['order_words','tax_rate',r.id,'name'], r.name))
                       ORDER BY r.id)
                       FROM (VALUES (placed.metadata -> 'pricing_line_taxes'
                           -> substr(l.id, length('line_') + 1))) quoted(value)
                       JOIN public.tax_rate r ON r.id = quoted.value ->> 'id'
                           AND r.metadata ->> 'tenant' = placed.metadata ->> 'tenant'
                           AND r.deleted_at IS NULL), '[]'::jsonb) AS tax_lines
        ) words ON true
        WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
    ) lines;
$$;

CREATE FUNCTION shop.order_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    admin_view boolean := coalesce(body->>'admin' = 'true', false);
    fields text[] := string_to_array(translate(body->>'fields', '+ *', ''), ',');
    picked text[];
    result jsonb;
BEGIN
    IF body - ARRAY['admin','fields'] <> '{}' THEN PERFORM shop.reject(400); END IF;
    IF admin_view THEN picked := shop.admin_order_fields(body->>'fields'); END IF;

    -- The Admin document exposes the same projected columns and the same
    -- summary-derived minor-unit total as the Admin list, so no field selector
    -- can move the amount a shopper or an operator is quoted.
    WITH shaped AS (
        SELECT CASE WHEN admin_view THEN
            shop.order_document(o, true)
            || jsonb_build_object(
                'display_id', o.display_id, 'custom_display_id', o.custom_display_id,
                'summary', shop.admin_order_summary(summary.totals), 'version', o.version,
                'total', trim_scale(coalesce((summary.totals ->> 'current_order_total')::numeric * 100,
                    (o.metadata #>> '{quote,total}')::numeric, 0)),
                'email', o.email, 'locale', o.locale, 'currency_code', o.currency_code,
                'metadata', coalesce(o.metadata -> 'admin_metadata', '{}'::jsonb),
                'sales_channel_id', coalesce((SELECT sc.metadata ->> 'external_id'
                    FROM public.sales_channel sc
                    WHERE sc.id = o.sales_channel_id AND sc.deleted_at IS NULL), o.sales_channel_id),
                'customer_id', coalesce((SELECT c.id
                    FROM public.customer c WHERE c.id = o.customer_id AND c.deleted_at IS NULL
                      AND c.metadata->>'tenant' = t), o.customer_id),
                'created_at', o.created_at, 'updated_at', o.updated_at,
                'deleted_at', o.deleted_at, 'canceled_at', o.canceled_at,
                'fulfillments', (SELECT coalesce(jsonb_agg(shop.fulfilladmin_document(f, o.id)
                    ORDER BY f.created_at, f.id), '[]'::jsonb)
                    FROM public.order_fulfillment link
                    JOIN public.fulfillment f ON f.id = link.fulfillment_id AND f.deleted_at IS NULL
                    WHERE link.order_id = o.id AND link.deleted_at IS NULL))
        ELSE
            shop.order_document(o, false)
            || jsonb_build_object(
                'email', o.email,
                'shipping_address', shop.orders_ops_address(o.shipping_address_id) - 'metadata',
                'fulfillments', (SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,
                    'shipped_at',f.shipped_at,'delivered_at',f.delivered_at) ORDER BY f.id),'[]'::jsonb)
                    FROM public.order_fulfillment link JOIN public.fulfillment f ON f.id=link.fulfillment_id
                    WHERE link.order_id=o.id AND link.deleted_at IS NULL AND f.deleted_at IS NULL AND f.canceled_at IS NULL))
            || CASE WHEN 'customer.email' = ANY(fields) THEN
                jsonb_build_object('customer', (SELECT jsonb_build_object('id',c.id,'email',c.email)
                    FROM public.customer c WHERE c.id=o.customer_id AND c.deleted_at IS NULL
                      AND c.metadata->>'tenant'=t AND c.metadata->>'subject'=who))
                ELSE '{}'::jsonb END
            || CASE WHEN 'cart.id' = ANY(fields) THEN
                jsonb_build_object('cart', (SELECT jsonb_build_object('id',link.cart_id)
                    FROM public.order_cart link WHERE link.order_id=o.id AND link.deleted_at IS NULL LIMIT 1))
                ELSE '{}'::jsonb END
        END AS doc, o AS placed
        FROM public."order" o
        LEFT JOIN LATERAL (
            SELECT s.totals FROM public.order_summary s
            WHERE s.order_id = o.id AND s.version = o.version AND s.deleted_at IS NULL
            ORDER BY s.id LIMIT 1
        ) summary ON true
        WHERE o.id = rid AND o.deleted_at IS NULL AND NOT o.is_draft_order
          AND o.metadata->>'tenant' = t AND (admin_view OR o.metadata->>'subject' = who)
    )
    -- Admin relations expand only the requested groups, after projection has
    -- narrowed the document. An unqualified Admin read keeps the addresses the
    -- order was placed with and the shipping methods it was fulfilled under, the
    -- way the Admin console opens an order. Store reads never reach them.
    SELECT jsonb_build_object('order',
        CASE WHEN admin_view AND body ? 'fields'
            THEN shop.owner_project(shaped.doc, picked, 'items') ELSE shaped.doc END
        || CASE WHEN admin_view THEN shop.admin_order_relations(shaped.placed,
                CASE WHEN body ? 'fields' THEN picked
                    ELSE picked || ARRAY['shipping_address','billing_address','shipping_methods'] END)
            ELSE '{}'::jsonb END) INTO result
    FROM shaped;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF admin_view THEN RETURN result; END IF;
    RETURN jsonb_build_object('type', 'order') || result;
END;
$$;

CREATE FUNCTION shop.order_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF (body->>'admin' = 'true') IS NOT TRUE THEN
        SELECT jsonb_build_object('orders', coalesce(jsonb_agg(jsonb_build_object(
            'id', o.id, 'status', o.metadata->>'status', 'payment', shop.order_payment(o.entry),
            'currency', o.currency_code, 'total', o.metadata->'quote'->'total',
            'placed', o.created_at
        ) ORDER BY o.created_at DESC, o.id), '[]'::jsonb)) INTO result
        FROM (
            SELECT placed AS entry, placed.id, placed.metadata, placed.currency_code, placed.created_at
            FROM public."order" placed
            WHERE placed.metadata->>'tenant' = t AND placed.metadata->>'subject' = who
              AND placed.deleted_at IS NULL AND NOT placed.is_draft_order
            ORDER BY placed.created_at DESC, placed.id LIMIT 100
        ) o;
        RETURN result;
    END IF;

    RETURN shop.admin_order_list(t, body);
END;
$$;
