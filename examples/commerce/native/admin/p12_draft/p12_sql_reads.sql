-- p12 Draft Orders: SQL read helpers for list/detail projections
-- These supplement the existing shop.api_drafts_list and shop.api_drafts_get
-- in native/admin/edits/20_drafts.sql by providing focused read utilities
-- for field selection, filtering refinements, and response shaping.

-- Read-only access to draft order metadata for projection building
GRANT SELECT ON public."order", public.order_change, public.order_item,
    public.order_line_item, public.order_shipping, public.order_shipping_method,
    public.order_promotion, public.promotion TO shop;

-- p12_draft_count: Count draft orders matching tenant and filter criteria
-- Used for pagination metadata without loading full documents
CREATE FUNCTION shop.p12_draft_count(
    t text,
    id_filter text DEFAULT NULL,
    customer_id_filter text DEFAULT NULL,
    region_id_filter text DEFAULT NULL,
    sales_channel_id_filter text DEFAULT NULL,
    q_filter text DEFAULT NULL,
    status_filter text DEFAULT NULL
) RETURNS bigint
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT count(*)
    FROM public."order" o
    LEFT JOIN LATERAL shop.draft_active(o) c ON c.id IS NOT NULL
    WHERE o.metadata->>'tenant' = t
      AND (o.is_draft_order OR o.metadata->>'draft_converted' = 'true')
      AND o.deleted_at IS NULL
      AND (id_filter IS NULL OR o.id = id_filter)
      AND (customer_id_filter IS NULL OR o.metadata->>'draft_customer' = customer_id_filter)
      AND (region_id_filter IS NULL OR o.region_id = region_id_filter)
      AND (sales_channel_id_filter IS NULL OR o.sales_channel_id = sales_channel_id_filter)
      AND (q_filter IS NULL OR strpos(lower(concat_ws(' ', o.id, o.email, o.metadata->>'subject')),
           lower(q_filter)) > 0)
      AND (status_filter IS NULL OR status_filter = CASE c.status
           WHEN 'pending' THEN 'editing' WHEN 'requested' THEN 'requested'
           ELSE CASE WHEN o.is_draft_order THEN 'open' ELSE 'completed' END END)
$$;

-- p12_draft_ids_page: Return ordered draft order IDs for a page window
-- Separates ID resolution from document assembly for efficient pagination
CREATE FUNCTION shop.p12_draft_ids_page(
    t text,
    page_limit integer,
    page_offset integer,
    id_filter text DEFAULT NULL,
    customer_id_filter text DEFAULT NULL,
    region_id_filter text DEFAULT NULL,
    sales_channel_id_filter text DEFAULT NULL,
    q_filter text DEFAULT NULL,
    status_filter text DEFAULT NULL
) RETURNS TABLE(draft_id text, created_at timestamptz)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT o.id, o.created_at
    FROM public."order" o
    LEFT JOIN LATERAL shop.draft_active(o) c ON c.id IS NOT NULL
    WHERE o.metadata->>'tenant' = t
      AND (o.is_draft_order OR o.metadata->>'draft_converted' = 'true')
      AND o.deleted_at IS NULL
      AND (id_filter IS NULL OR o.id = id_filter)
      AND (customer_id_filter IS NULL OR o.metadata->>'draft_customer' = customer_id_filter)
      AND (region_id_filter IS NULL OR o.region_id = region_id_filter)
      AND (sales_channel_id_filter IS NULL OR o.sales_channel_id = sales_channel_id_filter)
      AND (q_filter IS NULL OR strpos(lower(concat_ws(' ', o.id, o.email, o.metadata->>'subject')),
           lower(q_filter)) > 0)
      AND (status_filter IS NULL OR status_filter = CASE c.status
           WHEN 'pending' THEN 'editing' WHEN 'requested' THEN 'requested'
           ELSE CASE WHEN o.is_draft_order THEN 'open' ELSE 'completed' END END)
    ORDER BY o.created_at DESC, o.id
    LIMIT page_limit OFFSET page_offset
$$;

-- p12_draft_detail_fields: Extract specific fields from a draft order document
-- Supports the ?fields= query parameter for selective field inclusion
CREATE FUNCTION shop.p12_draft_detail_fields(
    placed public."order",
    snapshot jsonb,
    requested_fields text[] DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN requested_fields IS NULL OR array_length(requested_fields, 1) IS NULL THEN
            shop.draft_document(placed, snapshot,
                CASE WHEN placed.is_draft_order THEN 'open' ELSE 'completed' END)
        ELSE
            jsonb_strip_nulls(jsonb_build_object(
                'id', CASE WHEN 'id' = ANY(requested_fields) THEN placed.id END,
                'status', CASE WHEN 'status' = ANY(requested_fields) THEN
                    CASE WHEN placed.is_draft_order THEN 'open' ELSE 'completed' END END,
                'email', CASE WHEN 'email' = ANY(requested_fields) THEN placed.email END,
                'region_id', CASE WHEN 'region_id' = ANY(requested_fields) THEN placed.region_id END,
                'currency_code', CASE WHEN 'currency_code' = ANY(requested_fields) THEN placed.currency_code END,
                'customer_id', CASE WHEN 'customer_id' = ANY(requested_fields) THEN placed.metadata->>'draft_customer' END,
                'sales_channel_id', CASE WHEN 'sales_channel_id' = ANY(requested_fields) THEN placed.sales_channel_id END,
                'locale', CASE WHEN 'locale' = ANY(requested_fields) THEN placed.locale END,
                'version', CASE WHEN 'version' = ANY(requested_fields) THEN shop.draft_revision(placed) END,
                'created_at', CASE WHEN 'created_at' = ANY(requested_fields) THEN placed.created_at END,
                'updated_at', CASE WHEN 'updated_at' = ANY(requested_fields) THEN placed.updated_at END,
                'subtotal', CASE WHEN 'subtotal' = ANY(requested_fields) THEN shop.draft_amount(snapshot) END,
                'items', CASE WHEN 'items' = ANY(requested_fields) OR 'items.*' = ANY(requested_fields) THEN
                    coalesce((SELECT jsonb_agg(shop.draft_display(placed, line, false) ORDER BY ordinal)
                        FROM jsonb_array_elements(snapshot->'items') WITH ORDINALITY AS lines(line, ordinal)), '[]') END,
                'shipping_methods', CASE WHEN 'shipping_methods' = ANY(requested_fields) OR 'shipping_methods.*' = ANY(requested_fields) THEN
                    coalesce((SELECT jsonb_agg(shop.draft_display(placed, method, true) ORDER BY ordinal)
                        FROM jsonb_array_elements(snapshot->'shipping_methods') WITH ORDINALITY AS methods(method, ordinal)), '[]') END,
                'promo_codes', CASE WHEN 'promo_codes' = ANY(requested_fields) THEN snapshot->'promo_codes' END,
                'metadata', CASE WHEN 'metadata' = ANY(requested_fields) THEN coalesce(placed.metadata->'draft_details', '{}') END,
                'shipping_address', CASE WHEN 'shipping_address' = ANY(requested_fields) THEN shop.draft_address_document(placed.shipping_address_id) END,
                'billing_address', CASE WHEN 'billing_address' = ANY(requested_fields) THEN shop.draft_address_document(placed.billing_address_id) END
            ))
    END
$$;

-- p12_draft_tax_summary: Compute tax totals for a draft order preview
-- Extracts tax information from tax_lines for response projection
CREATE FUNCTION shop.p12_draft_tax_summary(snapshot jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'item_tax_total', coalesce(sum((line->>'unit_price')::numeric * (line->>'quantity')::numeric *
            coalesce((jsonb_array_length(line->'tax_lines') > 0)::int *
                coalesce((line->'tax_lines'->0->>'rate')::numeric, 0) / 100, 0)), 0),
        'shipping_tax_total', 0,
        'tax_total', coalesce(sum((line->>'unit_price')::numeric * (line->>'quantity')::numeric *
            coalesce((jsonb_array_length(line->'tax_lines') > 0)::int *
                coalesce((line->'tax_lines'->0->>'rate')::numeric, 0) / 100, 0)), 0)
    )
    FROM jsonb_array_elements(snapshot->'items') AS line
$$;

-- p12_draft_promotion_details: Resolve promotion metadata for linked promo codes
-- Returns promotion details including rules and application methods for READ projection
CREATE FUNCTION shop.p12_draft_promotion_details(t text, codes jsonb) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'code', coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code),
        'type', p.type,
        'is_automatic', coalesce((p.metadata->>'is_automatic')::boolean, false),
        'application_method', jsonb_build_object(
            'type', m.type,
            'value', m.value,
            'currency_code', m.currency_code,
            'max_quantity', m.max_quantity,
            'buy_rules_min_quantity', m.buy_rules_min_quantity
        ),
        'rules', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
                'attribute', r.attribute,
                'operator', r.operator,
                'values', (SELECT jsonb_agg(rv.value ORDER BY rv.id) FROM public.promotion_rule_value rv WHERE rv.promotion_rule_id = r.id AND rv.deleted_at IS NULL)
            ))
            FROM public.promotion_rule r
            WHERE r.promotion_id = p.id AND r.deleted_at IS NULL
        ), '[]')
    )), '[]')
    FROM jsonb_array_elements_text(codes) AS code_arr(code)
    JOIN public.promotion p ON coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = code_arr.code
        AND coalesce(p.metadata #>> '{_bloodline,tenant}', p.metadata->>'tenant') = t
        AND p.deleted_at IS NULL
    LEFT JOIN public.promotion_application_method m ON m.promotion_id = p.id AND m.deleted_at IS NULL
    GROUP BY p.id, p.type, m.type, m.value, m.currency_code, m.max_quantity, m.buy_rules_min_quantity
$$;

-- p12_draft_item_adjustments: Compute per-item discount adjustments from promotions
-- Builds the adjustments array expected in the preview response
CREATE FUNCTION shop.p12_draft_item_adjustments(
    t text,
    items jsonb,
    promo_codes jsonb,
    subtotal numeric
) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]';
    code text;
    promo record;
    item jsonb;
    adjustment_amount numeric;
BEGIN
    IF jsonb_array_length(promo_codes) = 0 THEN RETURN result; END IF;

    code := promo_codes->>0;
    SELECT p.id, m.type, m.value, m.currency_code,
        coalesce((p.metadata#>>'{_bloodline,minimum}')::numeric, 0) as minimum,
        coalesce(nullif((p.metadata#>>'{_bloodline,cap}')::numeric, 0), 999999999) as cap
    INTO promo
    FROM public.promotion p
    JOIN public.promotion_application_method m ON m.promotion_id = p.id AND m.deleted_at IS NULL
    WHERE coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = code
      AND coalesce(p.metadata #>> '{_bloodline,tenant}', p.metadata->>'tenant') = t
      AND p.deleted_at IS NULL AND p.status = 'active'
    ORDER BY m.id LIMIT 1;

    IF NOT FOUND THEN RETURN result; END IF;
    IF promo.minimum > subtotal THEN RETURN result; END IF;

    CASE promo.type
        WHEN 'percentage' THEN
            adjustment_amount := trunc(promo.value * subtotal / 100);
        WHEN 'fixed' THEN
            adjustment_amount := promo.value;
        ELSE
            RETURN result;
    END CASE;

    adjustment_amount := least(subtotal - promo.minimum, greatest(0, adjustment_amount), promo.cap);

    -- Distribute adjustment proportionally across items
    FOR item IN SELECT value FROM jsonb_array_elements(items) LOOP
        DECLARE
            item_subtotal numeric := (item->>'unit_price')::numeric * (item->>'quantity')::numeric;
            item_share numeric;
        BEGIN
            IF subtotal > 0 THEN
                item_share := round(adjustment_amount * item_subtotal / subtotal);
            ELSE
                item_share := 0;
            END IF;

            IF item_share > 0 THEN
                result := result || jsonb_build_object(
                    'code', code,
                    'amount', item_share,
                    'promotion_id', promo.id
                );
            END IF;
        END;
    END LOOP;

    RETURN result;
END $$;

-- p12_draft_shipping_adjustments: Compute per-shipping-method discount adjustments
CREATE FUNCTION shop.p12_draft_shipping_adjustments(
    t text,
    shipping_methods jsonb,
    promo_codes jsonb,
    shipping_total numeric
) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]';
    code text;
    promo record;
    method jsonb;
    adjustment_amount numeric;
BEGIN
    IF jsonb_array_length(promo_codes) = 0 OR jsonb_array_length(shipping_methods) = 0 THEN RETURN result; END IF;

    code := promo_codes->>0;
    SELECT p.id, m.type, m.value
    INTO promo
    FROM public.promotion p
    JOIN public.promotion_application_method m ON m.promotion_id = p.id AND m.deleted_at IS NULL
    WHERE coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = code
      AND coalesce(p.metadata #>> '{_bloodline,tenant}', p.metadata->>'tenant') = t
      AND p.deleted_at IS NULL AND p.status = 'active'
      AND m.target_type = 'shipping'
    ORDER BY m.id LIMIT 1;

    IF NOT FOUND THEN RETURN result; END IF;

    CASE promo.type
        WHEN 'fixed' THEN
            adjustment_amount := least(promo.value, shipping_total);
        WHEN 'percentage' THEN
            adjustment_amount := trunc(promo.value * shipping_total / 100);
        ELSE
            RETURN result;
    END CASE;

    -- Apply to first shipping method (Medusa typically has one shipping method per draft)
    method := shipping_methods->0;
    IF method IS NOT NULL AND adjustment_amount > 0 THEN
        result := jsonb_build_array(jsonb_build_object(
            'code', code,
            'amount', adjustment_amount,
            'promotion_id', promo.id
        ));
    END IF;

    RETURN result;
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
