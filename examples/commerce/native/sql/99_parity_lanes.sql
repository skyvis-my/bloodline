-- Migration: Add missing schema for parity lanes
-- This adds all tables, columns, and functions needed by p01-p20

-- Enable pgcrypto for gen_random_bytes
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============================================================
-- TABLES
-- ============================================================

-- p01_rbac: Role-based access control
CREATE TABLE IF NOT EXISTS public.rbac_role (
    id text PRIMARY KEY,
    name text NOT NULL,
    description text,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- p01_rbac: Add deleted_at to rbac_role if table already exists
ALTER TABLE public.rbac_role ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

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
    deleted_at timestamptz,
    metadata jsonb DEFAULT '{}'::jsonb
);

-- ============================================================
-- COLUMNS
-- ============================================================

-- p02_auth: Add external_id to sales_channel
ALTER TABLE public.sales_channel ADD COLUMN IF NOT EXISTS external_id text;

-- p02_auth: MFA challenge table
CREATE TABLE IF NOT EXISTS public.auth_mfa_challenge (
    id text PRIMARY KEY,
    auth_identity_id text NOT NULL,
    code text,
    completed_at timestamptz,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p03_cart: Shipping option price table
CREATE TABLE IF NOT EXISTS public.shipping_option_price (
    id text PRIMARY KEY,
    shipping_option_id text NOT NULL,
    price_id text NOT NULL,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p07_promotion: Pricing rule table
CREATE TABLE IF NOT EXISTS public.pricing_rule (
    id text PRIMARY KEY,
    pricing_id text NOT NULL,
    type text NOT NULL,
    value text,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p07_promotion: Promotion campaign budget usage table
CREATE TABLE IF NOT EXISTS public.promotion_campaign_budget_usage (
    id text PRIMARY KEY,
    budget_id text NOT NULL,
    attribute_value text,
    used integer DEFAULT 0,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- p12_draft: Promotion rule table
CREATE TABLE IF NOT EXISTS public.promotion_rule (
    id text PRIMARY KEY,
    promotion_id text NOT NULL,
    attribute text,
    operator text,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p12_draft: Add promotion_id to promotion_rule if table already exists
ALTER TABLE public.promotion_rule ADD COLUMN IF NOT EXISTS promotion_id text;
ALTER TABLE public.promotion_rule ADD COLUMN IF NOT EXISTS attribute text;
ALTER TABLE public.promotion_rule ADD COLUMN IF NOT EXISTS operator text;
ALTER TABLE public.promotion_rule ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

-- p12_draft: Promotion rule value table
CREATE TABLE IF NOT EXISTS public.promotion_rule_value (
    id text PRIMARY KEY,
    promotion_rule_id text NOT NULL,
    value text,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p12_draft: Promotion application method table
CREATE TABLE IF NOT EXISTS public.promotion_application_method (
    id text PRIMARY KEY,
    promotion_id text NOT NULL,
    type text,
    value numeric,
    currency_code text,
    max_quantity integer,
    buy_rules_min_quantity integer,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p10_translation: Pricing campaign table
CREATE TABLE IF NOT EXISTS public.pricing_campaign (
    id text PRIMARY KEY,
    pricing_id text NOT NULL,
    name text,
    status text,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p07_promotion: Promotion campaign table
CREATE TABLE IF NOT EXISTS public.promotion_campaign (
    id text PRIMARY KEY,
    name text,
    metadata jsonb DEFAULT '{}'::jsonb,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p07_promotion: Add metadata to promotion_campaign if table already exists
ALTER TABLE public.promotion_campaign ADD COLUMN IF NOT EXISTS metadata jsonb DEFAULT '{}'::jsonb;

-- p17_workspace: Workspace view table
CREATE TABLE IF NOT EXISTS public.workspace_view (
    id text PRIMARY KEY,
    name text NOT NULL,
    workspace_id text,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- p03_cart: Add currency_code to cart
ALTER TABLE public.cart ADD COLUMN IF NOT EXISTS currency_code text DEFAULT 'USD';

-- p03_cart: Add currency_code to promotion
ALTER TABLE public.promotion ADD COLUMN IF NOT EXISTS currency_code text;

-- p07_promotion: Add metadata to customer if not exists
ALTER TABLE public.customer ADD COLUMN IF NOT EXISTS metadata jsonb DEFAULT '{}'::jsonb;

-- p12_draft: Add shipping_profile_id to product
ALTER TABLE public.product ADD COLUMN IF NOT EXISTS shipping_profile_id text;

-- p18_identity: Add result column to critical.journal
ALTER TABLE critical.journal ADD COLUMN IF NOT EXISTS result jsonb;
ALTER TABLE critical.journal ADD COLUMN IF NOT EXISTS idempotency_key text;
ALTER TABLE critical.journal ADD COLUMN IF NOT EXISTS tenant text;
ALTER TABLE critical.journal ADD COLUMN IF NOT EXISTS committed_at timestamptz;

-- p20_catalog: Add value column to translation table
ALTER TABLE public.translation ADD COLUMN IF NOT EXISTS value text;
ALTER TABLE public.translation ADD COLUMN IF NOT EXISTS resource_type text;
ALTER TABLE public.translation ADD COLUMN IF NOT EXISTS resource_id text;
ALTER TABLE public.translation ADD COLUMN IF NOT EXISTS field_name text;
ALTER TABLE public.translation ADD COLUMN IF NOT EXISTS locale_code text;

-- ============================================================
-- FUNCTIONS
-- ============================================================

-- p07_promotion: pricing_rules_data (returns jsonb for parity lanes)
CREATE OR REPLACE FUNCTION shop.pricing_rules_data(
    p_tenant text,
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

-- p10_translation: pricing_campaigns_data (returns jsonb for parity lanes)
CREATE OR REPLACE FUNCTION shop.pricing_campaigns_data(
    p_tenant text,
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

-- p17_workspace: native_view_models (early definition for parity lanes)
DROP FUNCTION IF EXISTS shop.native_view_models();
CREATE FUNCTION shop.native_view_models()
RETURNS TABLE(entity text, model text)
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    VALUES ('api_keys','api_key'), ('carts','cart'), ('campaigns','promotion_campaign'),
           ('channels','sales_channel'), ('collections','product_collection'),
           ('customers','customer'), ('exchanges','order_exchange'),
           ('fulfillment_providers','fulfillment_provider'), ('fulfillment_sets','fulfillment_set'),
           ('fulfillments','fulfillment'), ('groups','customer_group'), ('inventory_items','inventory_item'),
           ('locations','stock_location'), ('orders','order'), ('prices','price'),
           ('products','product'), ('promotions','promotion'), ('regions','region'),
           ('reservations','reservation'), ('return_reasons','return_reason'), ('returns','return'),
           ('sales_channels','sales_channel'), ('shipping_options','shipping_option'),
           ('shipping_profiles','shipping_profile'), ('tax_rates','tax_rate'),
           ('users','user'), ('variants','product_variant'), ('workflows','workflow');
$$;

-- p10_translation: pricing_campaigns_handle
CREATE OR REPLACE FUNCTION shop.pricing_campaigns_handle(
    p_campaign jsonb
) RETURNS text
LANGUAGE sql
STABLE
AS $$
    SELECT p_campaign->>'handle';
$$;

-- ============================================================
-- p01_rbac: authorization tables for the Admin gate (lane admin)
-- ============================================================

-- Which grants one operation number needs. `when_key` names a request-body array that makes
-- an extra grant necessary, the shape an upstream `authorizeIfNecessary` guard takes.
CREATE TABLE IF NOT EXISTS public.rbac_route_policy (
    route integer NOT NULL,
    grant_resource text NOT NULL,
    grant_action text NOT NULL,
    when_key text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (route, grant_resource, grant_action, when_key)
);

-- Seats bind a role to one trusted request subject inside one tenant. The pair comes from the
-- authenticated actor, never from request input.
CREATE TABLE IF NOT EXISTS public.rbac_actor_role (
    tenant text NOT NULL,
    subject text NOT NULL,
    role_id text NOT NULL REFERENCES public.rbac_role(id),
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, subject, role_id)
);

CREATE INDEX IF NOT EXISTS rbac_actor_role_tenant_subject
    ON public.rbac_actor_role (tenant, subject) WHERE deleted_at IS NULL;

-- The application's runtime role reads the catalog to decide and never writes it.
GRANT SELECT ON public.rbac_role, public.rbac_permission,
    public.rbac_route_policy, public.rbac_actor_role TO shop;

-- p17_workspace: native_view_columns
CREATE OR REPLACE FUNCTION shop.native_view_columns(
    t text,
    named text
) RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT '[]'::jsonb;
$$;

