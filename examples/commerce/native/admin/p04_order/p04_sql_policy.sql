-- P04 SQL policy: authorization and policy verification helpers for admin order
-- reads, cancellation, RMA flows, transfer and totals.
--
-- Every function is prefixed p04_ and lives in the shop schema.
-- These supplement the validation helpers in p04_sql_validate.sql and the
-- write helpers in p04_sql_writes.sql with policy-level verification functions
-- that audit authorization invariants.
--
-- The other p04 files define:
--   p04_sql_validate.sql: input validation (body shape, email, locale, status, etc.)
--   p04_sql_writes.sql: write-side helpers (customer linking, delivery address, etc.)
--   p04_sql_reads.sql: read-side documentation
--
-- This file adds policy verification functions that are not input validators
-- but rather audit and consistency checks for authorization behavior.

-- ============================================================================
-- Cancel credit line composition audit
-- ============================================================================

-- Compute the credit line composition that a cancel operation should produce.
-- This makes the rules from declarations 98-100 explicit and auditable:
--   1. Only captured payment amounts create credit lines (declaration 98)
--   2. Pre-existing refunds are not double-counted (declaration 99)
--   3. All-canceled payments produce zero credit lines (declaration 100)
--
-- Returns a JSON object with:
--   total_captured: sum of all captured amounts across all payments (minor units)
--   total_refunded: sum of all succeeded refunds recorded before cancel (minor units)
--   net_credit: the credit line amount that cancel should create (minor units)
--   payment_count: number of non-canceled payments
--   captured_payment_count: number of payments with captures
CREATE FUNCTION shop.p04_cancel_credit_composition(tenant text, order_id text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    -- Verify tenant scoping before computing composition.
    IF NOT EXISTS (
        SELECT FROM public."order" o
        WHERE o.id = order_id AND o.metadata->>'tenant' = tenant
          AND o.deleted_at IS NULL AND NOT o.is_draft_order
    ) THEN
        PERFORM shop.reject(404);
    END IF;

    SELECT jsonb_build_object(
        'total_captured', trim_scale(coalesce(caps.total, 0) * 100),
        'total_refunded', trim_scale(coalesce(refs.total, 0) * 100),
        'net_credit', trim_scale((coalesce(caps.total, 0) - coalesce(refs.total, 0)) * 100),
        'payment_count', coalesce(counts.payments, 0),
        'captured_payment_count', coalesce(counts.captured, 0)
    ) INTO result
    FROM (VALUES (1)) AS anchor(n)
    CROSS JOIN LATERAL (
        SELECT sum(c.amount) AS total
        FROM public.payment p
        JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
        WHERE p.payment_collection_id IN (
            SELECT pc.id FROM public.order_payment_collection link
            JOIN public.payment_collection pc ON pc.id = link.payment_collection_id
            WHERE link.order_id = order_id AND link.deleted_at IS NULL
              AND pc.deleted_at IS NULL AND pc.metadata->>'tenant' = tenant
        )
        AND p.deleted_at IS NULL AND p.canceled_at IS NULL
    ) caps
    CROSS JOIN LATERAL (
        SELECT sum(r.amount) AS total
        FROM public.payment p
        JOIN public.refund r ON r.payment_id = p.id AND r.deleted_at IS NULL AND r.status = 'succeeded'
        WHERE p.payment_collection_id IN (
            SELECT pc.id FROM public.order_payment_collection link
            JOIN public.payment_collection pc ON pc.id = link.payment_collection_id
            WHERE link.order_id = order_id AND link.deleted_at IS NULL
              AND pc.deleted_at IS NULL AND pc.metadata->>'tenant' = tenant
        )
        AND p.deleted_at IS NULL AND p.canceled_at IS NULL
    ) refs
    CROSS JOIN LATERAL (
        SELECT count(*) AS payments,
               count(*) FILTER (WHERE has_cap.has_capture) AS captured
        FROM public.payment p
        LEFT JOIN LATERAL (
            SELECT true AS has_capture FROM public.capture c
            WHERE c.payment_id = p.id AND c.deleted_at IS NULL LIMIT 1
        ) has_cap ON true
        WHERE p.payment_collection_id IN (
            SELECT pc.id FROM public.order_payment_collection link
            JOIN public.payment_collection pc ON pc.id = link.payment_collection_id
            WHERE link.order_id = order_id AND link.deleted_at IS NULL
              AND pc.deleted_at IS NULL AND pc.metadata->>'tenant' = tenant
        )
        AND p.deleted_at IS NULL AND p.canceled_at IS NULL
    ) counts;

    RETURN result;
END;
$$;

-- ============================================================================
-- Store fulfillment masking validation
-- ============================================================================

-- Verify that a store-facing order document does not expose fulfillment
-- provider data. Declaration 112 requires that fulfillments[].data,
-- fulfillments[].metadata, and fulfillments[].provider_id are undefined.
--
-- This function checks a fulfillment array and returns true when it is
-- properly masked (no provider data fields present).
CREATE FUNCTION shop.p04_store_fulfillment_is_masked(fulfillments jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN jsonb_typeof(fulfillments) IS DISTINCT FROM 'array' THEN false
        WHEN jsonb_array_length(fulfillments) = 0 THEN true
        ELSE NOT EXISTS (
            SELECT FROM jsonb_array_elements(fulfillments) f
            WHERE f ? 'data' OR f ? 'metadata' OR f ? 'provider_id'
        )
    END;
$$;

-- ============================================================================
-- Admin changes token stripping validation
-- ============================================================================

-- Verify that order change actions have transfer tokens stripped from their
-- details. The response-shape notes in 01-upstream-contracts.md specify that
-- GET /admin/orders/:id/changes and GET /admin/orders/:id/preview remove
-- actions[].details.token before responding.
--
-- Returns true when no action in the changes array contains a token field
-- in its details.
CREATE FUNCTION shop.p04_admin_changes_token_stripped(changes jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN jsonb_typeof(changes) IS DISTINCT FROM 'array' THEN false
        WHEN jsonb_array_length(changes) = 0 THEN true
        ELSE NOT EXISTS (
            SELECT FROM jsonb_array_elements(changes) c
            CROSS JOIN LATERAL jsonb_array_elements(coalesce(c->'actions', '[]'::jsonb)) a
            WHERE a->'details' ? 'token'
        )
    END;
$$;

-- ============================================================================
-- Order totals consistency check
-- ============================================================================

-- Verify that order totals are consistent between the order quote and the
-- order summary. This implements the policy behind declarations 4-15:
-- regardless of field selection, the total must be the same.
--
-- Returns a JSON object with the totals from both sources for comparison.
CREATE FUNCTION shop.p04_order_totals_consistency(tenant text, order_id text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
    quote_total numeric;
    summary_total numeric;
BEGIN
    -- Quote total from the order metadata (minor units).
    SELECT (placed.metadata#>>'{quote,total}')::numeric INTO quote_total
    FROM public."order" placed
    WHERE placed.id = order_id AND placed.metadata->>'tenant' = tenant
      AND placed.deleted_at IS NULL AND NOT placed.is_draft_order;

    -- Summary total from order_summary (stored in major units, convert to minor).
    SELECT (s.totals->>'current_order_total')::numeric * 100 INTO summary_total
    FROM public.order_summary s
    WHERE s.order_id = order_id AND s.deleted_at IS NULL
    ORDER BY s.version DESC, s.id DESC LIMIT 1;

    IF quote_total IS NULL THEN
        PERFORM shop.reject(404);
    END IF;

    SELECT jsonb_build_object(
        'order_id', order_id,
        'quote_total', trim_scale(coalesce(quote_total, 0)),
        'summary_total', trim_scale(coalesce(summary_total, 0)),
        'consistent', coalesce(quote_total, 0) = coalesce(summary_total, 0)
    ) INTO result;

    RETURN result;
END;
$$;

-- ============================================================================
-- Store order customer isolation check
-- ============================================================================

-- Verify that a store order list request is scoped to the authenticated
-- customer. Returns the order if the customer owns it, rejects otherwise.
-- This consolidates declaration 108 (unauthenticated rejection) and
-- declaration 110 (cross-order pivot prevention).
--
-- Note: Store order detail is unauthenticated (UUID acts as bearer per the
-- response-shape notes in 01-upstream-contracts.md). This function is for
-- list-scoping checks where customer_id must match.
CREATE FUNCTION shop.p04_store_order_customer_scope(tenant text, customer_subject text, order_id text)
RETURNS public."order" LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND o.metadata->>'tenant' = tenant;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF placed.metadata->>'subject' <> customer_subject THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN placed;
END;
$$;

-- ============================================================================
-- RBAC policy note: payment session authorize
-- ============================================================================

-- Declaration 106 (rbac.spec.ts): payment-sessions/authorize requires
-- payment_collection:update permission. In the native implementation, this
-- is enforced by the blanket admin check in admin_bridge.blood line 45:
--   if !actor.admin && req.route_id != admin.routes.INVITE_ACCEPT { fail .Denied }
-- All admin routes require the admin flag. The native implementation uses a
-- simpler admin/user model rather than fine-grained Medusa-style RBAC.
--
-- The SQL function shop.api_payadmin_authorize in 40_payments.sql handles
-- the actual authorization logic. No additional SQL policy function is needed
-- because the admin bridge enforces the admin flag before dispatch.

-- ============================================================================
-- Permissions
-- ============================================================================

REVOKE EXECUTE ON FUNCTION
    shop.p04_cancel_credit_composition(text, text),
    shop.p04_store_fulfillment_is_masked(jsonb),
    shop.p04_admin_changes_token_stripped(jsonb),
    shop.p04_order_totals_consistency(text, text),
    shop.p04_store_order_customer_scope(text, text, text)
FROM PUBLIC;
