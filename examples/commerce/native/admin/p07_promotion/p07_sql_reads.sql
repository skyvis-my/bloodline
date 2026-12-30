-- P07 Promotion Lane - SQL Read Paths
-- Implements missing read projections for promotion and campaign endpoints.
-- Builds on existing functions in pricing/promos.sql, pricing/rules.sql,
-- pricing/campaigns.sql and the p07_sql_writes.sql helpers.

-- Enrich a campaign document with budget usage records.
-- Takes an already-built campaign document (from pricing_campaigns_document)
-- and injects budget.usages when the budget exists and is attribute-based.
-- The budget_physical_id is the internal shop.pid form; the usages helper
-- expects the external ID, so we strip the prefix.
CREATE FUNCTION shop.p07_enrich_campaign_budget_usages(
    t text, doc jsonb, budget_physical_id text, budget_type text
) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN budget_physical_id IS NULL
          OR budget_type NOT IN ('use_by_attribute', 'spend_by_attribute')
        THEN doc
        ELSE jsonb_set(
            doc,
            ARRAY['budget', 'usages'],
            shop.p07_campaign_budget_usages(
                t, shop.pricing_campaigns_data(t, budget_physical_id)::text
            )
        )
    END;
$$;

-- Build a campaign list entry that includes budget usages when the caller
-- requests them via field selection.  This wraps pricing_campaigns_document
-- and adds the usages array for attribute-based budgets.
CREATE FUNCTION shop.p07_campaigns_doc_full(
    t text, campaign public.promotion_campaign,
    budget public.promotion_campaign_budget, fields text[]
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb := shop.pricing_campaigns_document(t, campaign, budget, fields);
    want_usages boolean;
BEGIN
    IF budget.id IS NULL
       OR budget.type NOT IN ('use_by_attribute', 'spend_by_attribute') THEN
        RETURN doc;
    END IF;
    SELECT EXISTS (
        SELECT FROM unnest(fields) AS f
        WHERE f IN ('budget', 'budget.usages', 'budget.usages.attribute_value',
                     'budget.usages.used')
    ) INTO want_usages;
    IF want_usages THEN
        doc := shop.p07_enrich_campaign_budget_usages(
            t, doc, budget.id, budget.type);
    END IF;
    RETURN doc;
END $$;

-- Projection helper for promotion list responses.
-- Returns the Medusa-shaped envelope: { promotions, count, offset, limit }.
-- This matches what api_pricerules_list already returns, provided here as a
-- named reference so callers can verify the envelope shape.
CREATE FUNCTION shop.p07_promos_envelope(
    promotions jsonb, total_count bigint, page_offset integer, page_limit integer
) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'promotions', coalesce(promotions, '[]'::jsonb),
        'count', total_count,
        'offset', page_offset,
        'limit', page_limit
    );
$$;

-- Projection helper for campaign list responses.
-- Returns the Medusa-shaped envelope: { campaigns, count, limit, offset }.
CREATE FUNCTION shop.p07_campaigns_envelope(
    campaigns jsonb, total_count bigint, page_limit integer, page_offset integer
) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'campaigns', coalesce(campaigns, '[]'::jsonb),
        'count', total_count,
        'limit', page_limit,
        'offset', page_offset
    );
$$;
