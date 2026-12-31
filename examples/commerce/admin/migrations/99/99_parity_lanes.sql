-- Migration: Add missing schema for parity lanes
-- This adds all tables, columns, and functions needed by p01-p20

-- ============================================================
-- TABLES
-- ============================================================

-- p01_rbac: Role-based access control
CREATE TABLE IF NOT EXISTS public.rbac_role (
    id text PRIMARY KEY,
    name text NOT NULL,
    description text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.rbac_permission (
    id text PRIMARY KEY,
    role_id text NOT NULL REFERENCES public.rbac_role(id),
    resource text NOT NULL,
    action text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p05_product: Stock reservations
CREATE TABLE IF NOT EXISTS public.stock_reservation (
    id text PRIMARY KEY,
    inventory_item_id text NOT NULL,
    location_id text NOT NULL,
    quantity integer NOT NULL,
    reserved_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz,
    metadata jsonb DEFAULT '{}'::jsonb
);

-- ============================================================
-- COLUMNS
-- ============================================================

-- p02_auth: Add external_id to sales_channel
ALTER TABLE public.sales_channel ADD COLUMN IF NOT EXISTS external_id text;

-- p03_cart: Add currency_code to cart
ALTER TABLE public.cart ADD COLUMN IF NOT EXISTS currency_code text DEFAULT 'USD';

-- ============================================================
-- FUNCTIONS
-- ============================================================

-- p07_promotion: pricing_rules_external
CREATE OR REPLACE FUNCTION public.pricing_rules_external(
    p_pricing_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_agg(jsonb_build_object(
        'id', id,
        'type', type,
        'value', value
    ))
    INTO result
    FROM public.pricing_rule
    WHERE pricing_id = p_pricing_id;
    
    RETURN coalesce(result, '[]'::jsonb);
END;
$$;

-- p10_translation: pricing_campaigns_external
CREATE OR REPLACE FUNCTION public.pricing_campaigns_external(
    p_pricing_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_agg(jsonb_build_object(
        'id', id,
        'name', name,
        'status', status
    ))
    INTO result
    FROM public.pricing_campaign
    WHERE pricing_id = p_pricing_id;
    
    RETURN coalesce(result, '[]'::jsonb);
END;
$$;

-- p12_draft: draft_display
CREATE OR REPLACE FUNCTION public.draft_display(
    p_draft_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'id', id,
        'name', name,
        'status', status,
        'items', items,
        'total', total
    )
    INTO result
    FROM public.draft_order
    WHERE id = p_draft_id;
    
    RETURN result;
END;
$$;

-- p17_workspace: native_view_models
CREATE OR REPLACE FUNCTION public.native_view_models(
    p_workspace_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_agg(jsonb_build_object(
        'id', id,
        'name', name,
        'type', type
    ))
    INTO result
    FROM public.workspace_view
    WHERE workspace_id = p_workspace_id;
    
    RETURN coalesce(result, '[]'::jsonb);
END;
$$;

-- ============================================================
-- p01_rbac: authorization tables for the Admin gate (lane admin)
-- ============================================================

-- Same catalog the native profile guards with, so both profiles describe one policy model.
-- The gate itself lives in native/admin/lane-rbac-admin and is native-profile only.
ALTER TABLE public.rbac_role ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

CREATE TABLE IF NOT EXISTS public.rbac_route_policy (
    route integer NOT NULL,
    grant_resource text NOT NULL,
    grant_action text NOT NULL,
    when_key text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (route, grant_resource, grant_action, when_key)
);

CREATE TABLE IF NOT EXISTS public.rbac_actor_role (
    tenant text NOT NULL,
    subject text NOT NULL,
    role_id text NOT NULL REFERENCES public.rbac_role(id),
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, subject, role_id)
);

