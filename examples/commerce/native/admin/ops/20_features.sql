-- Deployment capabilities come from installed storage and handlers. The registry
-- is read-only, so a capability request never writes per-tenant bookkeeping.
CREATE FUNCTION shop.features_present(wanted text[]) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT NOT EXISTS (
        SELECT FROM unnest(wanted) AS requirement(relation)
        WHERE to_regclass(requirement.relation) IS NULL
    )
$$;

CREATE FUNCTION shop.features_file_present() RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT to_regprocedure('shop.api_file_upload(text,text,text,text,text,jsonb)') IS NOT NULL
$$;

CREATE FUNCTION shop.api_featureinfo_modules(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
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
END;
$$;

CREATE FUNCTION shop.api_featureinfo_plugins(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
    -- The native runner installs no application plugins. Provider and module
    -- registrations are separate and never appear in the plugin collection.
    RETURN jsonb_build_object('plugins', '[]'::jsonb);
END;
$$;

CREATE FUNCTION shop.api_featureinfo_flags(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE schema_flags jsonb;
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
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
END;
$$;

GRANT SELECT (metadata, deleted_at) ON public.tax_region TO shop;
