-- p17 read-path helpers: ownership-scoped view configuration reads and
-- response envelope validation. The core read functions already exist in
-- native/admin/shipping/12_views.sql, 11_layouts.sql and ops/20_features.sql.
-- These p17_ functions supplement the ownership check that Medusa spec
-- view-configurations.spec.ts:213 expects (400 when accessing another
-- user's view) and provide envelope shape verification helpers.

-- Ownership-scoped view configuration get.
-- Returns the view_configuration record only when the requesting actor owns
-- it or it is a system default. Raises 403 for another user's personal view,
-- matching Medusa spec #14 (view-configurations.spec.ts:213).
-- This function reads from the same public.view_configuration table used by
-- shop.api_viewconfig_get but adds the ownership predicate.
CREATE FUNCTION shop.p17_viewconfig_get_scoped(t text, who text, rid text, sub_id text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    found_view public.view_configuration;
BEGIN
    SELECT c.* INTO found_view FROM public.view_configuration c
    WHERE c.id = sub_id
      AND c.entity = named
      AND c.configuration->>'_bloodline_tenant' = t
      AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    -- System defaults are visible to everyone in the tenant.
    -- Personal views are visible only to their owner.
    IF found_view.user_id IS NOT NULL AND found_view.user_id <> who THEN
        PERFORM shop.reject(403);
    END IF;
    RETURN jsonb_build_object('view_configuration', shop.native_view_record(found_view));
END $$;

-- Ownership-scoped view configuration list.
-- This matches the existing shop.api_viewconfig_list filtering but is
-- provided as a p17_ function so the lane can verify the predicate
-- independently. Filters to system defaults and the requesting actor's
-- own views, excluding other users' personal views (Medusa spec #11).
CREATE FUNCTION shop.p17_viewconfig_list_scoped(t text, who text, rid text, room integer, skip integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    result jsonb;
BEGIN
    IF room > 100 OR skip > 10000 OR room < 0 OR skip < 0 THEN PERFORM shop.reject(400); END IF;

    WITH visible AS (
        SELECT c FROM public.view_configuration c
        WHERE c.entity = named
          AND c.configuration->>'_bloodline_tenant' = t
          AND c.deleted_at IS NULL
          AND (c.is_system_default OR c.user_id = who)
    ), paged AS (
        SELECT v.c FROM visible v
        ORDER BY (v.c).created_at DESC, (v.c).id DESC
        LIMIT room OFFSET skip
    )
    SELECT jsonb_build_object(
        'view_configurations', coalesce(jsonb_agg(shop.native_view_record(p.c)
            ORDER BY (p.c).created_at DESC, (p.c).id DESC), '[]'::jsonb),
        'count', (SELECT count(*) FROM visible),
        'offset', skip,
        'limit', room)
    INTO result FROM paged p;
    RETURN result;
END $$;

-- Layout configuration read with zone validation.
-- Supplements shop.api_layoutconfig_id_configuration with an explicit
-- existence check for the zone prefix, returning null configurations
-- when no personal or default layout exists for the zone.
CREATE FUNCTION shop.p17_layoutconfig_read(t text, who text, zone text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    stored_zone text := shop.shipping_layout_prefix(t) || zone;
    result jsonb;
BEGIN
    PERFORM shop.shipping_layout_validate_id(zone);
    SELECT jsonb_build_object(
        'personal_configuration',
        CASE WHEN personal.id IS NOT NULL THEN shop.shipping_layout_record(personal, zone) END,
        'default_configuration',
        CASE WHEN shared.id IS NOT NULL THEN shop.shipping_layout_record(shared, zone) END,
        'active_scope', CASE WHEN personal.id IS NOT NULL
            AND personal.configuration->>'_shop_scope' IS DISTINCT FROM 'default'
            THEN 'personal' ELSE 'default' END)
    INTO result
    FROM (SELECT stored_zone AS zone) requested
    LEFT JOIN public.layout_configuration personal
        ON personal.zone = requested.zone
        AND personal.user_id = who
        AND NOT personal.is_system_default
        AND personal.deleted_at IS NULL
    LEFT JOIN public.layout_configuration shared
        ON shared.zone = requested.zone
        AND shared.user_id IS NULL
        AND shared.is_system_default
        AND shared.deleted_at IS NULL;
    RETURN result;
END $$;

-- Feature flag summary read. Returns the same envelope as
-- shop.api_featureinfo_flags but in a p17_-prefixed function so the
-- lane can verify the response shape independently.
CREATE FUNCTION shop.p17_featureflag_summary(t text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE schema_flags jsonb;
BEGIN
    SELECT coalesce(jsonb_object_agg(f.key, true), '{}'::jsonb) INTO schema_flags
    FROM (VALUES
        ('order_draft_registry', ARRAY['public."order"']),
        ('order_edit_preview', ARRAY['public.order_change','public.order_change_action']),
        ('order_claim_workflow', ARRAY['public.order_claim','public.order_claim_item']),
        ('order_exchange_workflow', ARRAY['public.order_exchange','public.order_exchange_item']),
        ('payment_capture_records', ARRAY['public.capture']),
        ('payment_refund_requests', ARRAY['public.refund']),
        ('customer_credit_accounts', ARRAY['public.customer']),
        ('inventory_location_levels', ARRAY['public.inventory_level']),
        ('inventory_reservation_holds', ARRAY['public.reservation_item']),
        ('fulfillment_service_zones', ARRAY['public.service_zone']),
        ('product_option_values', ARRAY['public.product_option_value']),
        ('pricing_tax_inclusion', ARRAY['public.price_preference']),
        ('promotion_campaign_links', ARRAY['public.promotion','public.promotion_campaign']),
        ('translation_batch_writes', ARRAY['public.translation']),
        ('tax_rate_registry', ARRAY['public.tax_rate']),
        ('audit_trail_identity', ARRAY['critical.journal']),
        ('file_artifact_storage', ARRAY[]::text[]),
        ('store_command_replay', ARRAY['critical.command_history','critical.responses']),
        ('store_outbox_journal', ARRAY['public.notification','critical.journal']),
        ('user_invite_roles', ARRAY['public.invite','public.invite_rbac_role']),
        ('link_catalog_memberships', ARRAY['public.product_category_product','public.product_tags'])
    ) AS f(key, required_relations)
    WHERE shop.features_present(f.required_relations)
      AND (f.key <> 'file_artifact_storage' OR shop.features_file_present());

    RETURN jsonb_build_object('feature_flags', schema_flags || jsonb_build_object(
        'view_configurations', false,
        'tax_zones_configured', EXISTS (
            SELECT FROM public.tax_region z
            WHERE z.metadata->>'tenant' = t AND z.deleted_at IS NULL
        ),
        'region_registry_active', EXISTS (
            SELECT FROM public.region r
            WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
        )
    ));
END $$;

-- Module registry read. Returns the same envelope as
-- shop.api_featureinfo_modules but in a p17_-prefixed function.
CREATE FUNCTION shop.p17_module_registry()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN jsonb_build_object('modules', coalesce((
        SELECT jsonb_agg(jsonb_build_object('key', m.key) ORDER BY m.key)
        FROM (VALUES
            ('product', ARRAY['public.product','public.product_variant','public.product_category']),
            ('pricing', ARRAY['public.price','public.price_list','public.price_rule','public.price_preference']),
            ('cart', ARRAY['public.cart','public.cart_line_item']),
            ('promotion', ARRAY['public.promotion','public.promotion_campaign','public.promotion_rule']),
            ('customer', ARRAY['public.customer','public.customer_address','public.customer_group']),
            ('user', ARRAY['public."user"','public.invite']),
            ('store', ARRAY['public.store','public.store_locale']),
            ('region', ARRAY['public.region','public.region_country']),
            ('tax', ARRAY['public.tax_rate','public.tax_region','public.tax_rate_rule']),
            ('order', ARRAY['public."order"','public.order_change','public.return','public.return_reason']),
            ('fulfillment', ARRAY['public.fulfillment','public.shipping_option','public.shipping_profile','public.service_zone']),
            ('inventory', ARRAY['public.inventory_item','public.inventory_level','public.reservation_item','public.stock_location']),
            ('sales-channel', ARRAY['public.sales_channel','public.product_sales_channel']),
            ('payment', ARRAY['public.payment_collection','public.payment_session','public.capture','public.refund']),
            ('notification', ARRAY['public.notification']),
            ('audit', ARRAY['critical.journal']),
            ('event-bus', ARRAY['public.notification']),
            ('translation', ARRAY['public.translation','public.locale']),
            ('file', ARRAY[]::text[]),
            ('link', ARRAY['public.product_category_product','public.product_sales_channel','public.customer_group_customer'])
        ) AS m(key, required_relations)
        WHERE shop.features_present(m.required_relations)
          AND (m.key <> 'file' OR shop.features_file_present())
    ), '[]'::jsonb));
END $$;

-- View column discovery read. Returns the same envelope as
-- shop.api_viewconfig_columns but in a p17_-prefixed function.
CREATE FUNCTION shop.p17_view_columns(t text, raw_entity text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text;
    available text;
BEGIN
    BEGIN
        named := shop.native_view_entity(raw_entity);
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        SELECT string_agg(entity, ', ' ORDER BY entity) INTO available
        FROM (SELECT entity FROM shop.native_view_models() ORDER BY entity LIMIT 10) AS models;
        PERFORM shop.api_error(400, 'invalid_data', format(
            'Unsupported entity: %s. Available entities include: %s...',
            left(raw_entity, 64), available));
    END;
    RETURN jsonb_build_object('columns', shop.native_view_columns(t, named));
END $$;

-- View entities listing read. Returns the same envelope as
-- shop.api_viewconfig_entities but in a p17_-prefixed function.
CREATE FUNCTION shop.p17_view_entities(t text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    WITH saved AS (
        SELECT c.entity, count(*) AS total FROM public.view_configuration c
        WHERE c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL
        GROUP BY c.entity
    )
    SELECT jsonb_build_object('entities', jsonb_agg(jsonb_build_object(
               'name', m.entity, 'plural_name', m.entity,
               'title', initcap(replace(m.entity, '_', ' ')),
               'column_count', jsonb_array_length(shop.native_view_columns(t, m.entity)),
               'saved', coalesce(s.total, 0)) ORDER BY m.entity), 'count', count(*))
    FROM shop.native_view_models() m LEFT JOIN saved s USING (entity)
$$;

-- Active view configuration read. Returns the same envelope as
-- shop.api_viewconfig_active_get but in a p17_-prefixed function.
CREATE FUNCTION shop.p17_viewconfig_active_read(t text, who text, rid text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    picked text := shop.native_view_preference(t, who, named);
    standing boolean;
    found_view public.view_configuration;
BEGIN
    SELECT EXISTS (SELECT FROM public.view_configuration c
                   WHERE c.entity = named
                     AND c.configuration->>'_bloodline_tenant' = t
                     AND c.deleted_at IS NULL
                     AND c.is_system_default) INTO standing;
    SELECT c.* INTO found_view FROM public.view_configuration c
    WHERE c.entity = named
      AND c.configuration->>'_bloodline_tenant' = t
      AND c.deleted_at IS NULL
      AND (c.is_system_default OR (c.id = picked AND c.user_id = who))
    ORDER BY (c.id IS NOT DISTINCT FROM picked) DESC, c.created_at DESC, c.id DESC
    LIMIT 1;
    RETURN jsonb_build_object(
        'view_configuration',
        CASE WHEN found_view.id IS NOT NULL THEN shop.native_view_record(found_view) END,
        'is_default_active', coalesce(found_view.is_system_default, true),
        'default_type', CASE WHEN standing THEN 'system' ELSE 'code' END);
END $$;

-- Layout configurations listing read. Returns the same envelope as
-- shop.api_layoutconfig_configurations but in a p17_-prefixed function.
CREATE FUNCTION shop.p17_layoutconfig_list(t text, who text, zone_filter text,
    default_filter text, page_size integer, page_start integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    prefix text := shop.shipping_layout_prefix(t);
    result jsonb;
BEGIN
    IF page_size > 100 OR page_start > 10000 OR page_size < 0 OR page_start < 0 THEN
        PERFORM shop.reject(400);
    END IF;
    IF zone_filter IS NOT NULL THEN PERFORM shop.shipping_layout_validate_id(zone_filter); END IF;

    WITH visible AS (
        SELECT c.zone, c.id,
            shop.shipping_layout_record(c, substr(c.zone, length(prefix) + 1)) AS doc
        FROM public.layout_configuration c
        WHERE starts_with(c.zone, prefix)
          AND c.deleted_at IS NULL
          AND ((c.is_system_default AND c.user_id IS NULL)
               OR (NOT c.is_system_default AND c.user_id = who))
          AND (zone_filter IS NULL OR c.zone = prefix || zone_filter)
          AND (default_filter IS NULL OR c.is_system_default::text = default_filter)
    ), listed AS (
        SELECT * FROM visible ORDER BY zone, id LIMIT page_size OFFSET page_start
    )
    SELECT jsonb_build_object(
        'layout_configurations',
        coalesce((SELECT jsonb_agg(doc ORDER BY zone, id) FROM listed), '[]'::jsonb),
        'count', (SELECT count(*) FROM visible),
        'limit', page_size,
        'offset', page_start) INTO result;
    RETURN result;
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.p17_viewconfig_get_scoped(text, text, text, text),
    shop.p17_viewconfig_list_scoped(text, text, text, integer, integer),
    shop.p17_layoutconfig_read(text, text, text),
    shop.p17_featureflag_summary(text),
    shop.p17_module_registry(),
    shop.p17_view_columns(text, text),
    shop.p17_view_entities(text),
    shop.p17_viewconfig_active_read(text, text, text),
    shop.p17_layoutconfig_list(text, text, text, text, integer, integer)
FROM PUBLIC;
