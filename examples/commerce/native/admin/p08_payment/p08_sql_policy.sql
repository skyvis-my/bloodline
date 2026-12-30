-- P08 Payment SQL Policy: RBAC authorization and session replacement guards.
-- Complements p08_sql_writes.sql which covers idempotency, credit lines, epsilon, account holders.
-- All objects prefixed with p08_ to avoid collision with other lanes.

-- ============================================================================
-- 1. RBAC Permission Check for Mark-as-Paid (capture:create)
-- ============================================================================
-- Medusa requires capture:create permission for POST /admin/payment-collections/:id/mark-as-paid
-- This function checks if the acting user has the required permission.
-- In the native example, admin is flat-flagged; this provides the granular check point.
-- Covers declarations 49-50 (payment-collection/admin/rbac.spec.ts)

CREATE FUNCTION shop.p08_check_capture_create_permission(t text, who text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    has_permission boolean := false;
BEGIN
    -- In the native example, all admin users are implicitly granted capture:create.
    -- A production deployment would query a roles/permissions table.
    -- For parity testing, we return true for any valid admin identity on the tenant.
    SELECT EXISTS (
        SELECT FROM public.user u
        WHERE u.id = who AND u.metadata->>'tenant' = t
          AND (u.is_admin OR (u.metadata->'permissions' ? 'capture:create'))
    ) INTO has_permission;

    RETURN has_permission;
END;
$$;

-- ============================================================================
-- 2. Region Lookup Helpers (complement p08_sql_writes provider check)
-- ============================================================================
-- These helpers extract region IDs for carts/orders to support region-provider validation.

CREATE FUNCTION shop.p08_cart_region(cart_id text) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT c.region_id FROM public.cart c
    WHERE c.id = cart_id AND c.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.p08_order_region(order_id text) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT o.region_id FROM public."order" o
    WHERE o.id = order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order;
$$;

-- Validate provider against region for session creation
-- Uses shop.p08_provider_enabled_in_region from p08_sql_writes.sql
CREATE FUNCTION shop.p08_validate_provider_for_region(target_id text, provider_id text, is_order boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    region_id text;
BEGIN
    IF is_order THEN
        region_id := shop.p08_order_region(target_id);
    ELSE
        region_id := shop.p08_cart_region(target_id);
    END IF;

    IF region_id IS NULL THEN
        PERFORM shop.reject(404);
    END IF;

    -- pp_system_default (offline) is always allowed as a fallback
    IF provider_id = 'pp_system_default' THEN
        RETURN;
    END IF;

    -- Reuse the provider check from p08_sql_writes.sql
    IF NOT shop.p08_provider_enabled_in_region(provider_id, region_id) THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

-- ============================================================================
-- 3. Session-to-Account-Holder Linking
-- ============================================================================
-- Links a payment session to an existing account holder.
-- Account holder creation is handled by shop.p08_ensure_account_holder in p08_sql_writes.sql.

CREATE FUNCTION shop.p08_link_session_to_holder(session_id text, holder_id text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.payment_session
    SET account_holder_id = holder_id, updated_at = now()
    WHERE id = session_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

-- ============================================================================
-- 4. Payment Session Replacement Guards
-- ============================================================================
-- Medusa rejects replacing sessions in certain states.
-- Covers declarations 54-62 (payment-collection/store/replace-payment-session.spec.ts)

CREATE FUNCTION shop.p08_can_replace_session(session_id text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    session_status text;
    has_captured_payment boolean;
    has_canceled_payment boolean;
    is_fully_refunded boolean;
BEGIN
    SELECT s.status INTO session_status
    FROM public.payment_session s
    WHERE s.id = session_id AND s.deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    -- Reject pending_authorization
    IF session_status = 'pending_authorization' THEN
        RETURN false;
    END IF;

    -- No payment yet: can replace only if status is pending
    IF NOT EXISTS (
        SELECT FROM public.payment p
        WHERE p.payment_session_id = session_id AND p.deleted_at IS NULL
    ) THEN
        RETURN session_status = 'pending';
    END IF;

    -- Check if payment has captures (authorized or captured = cannot replace)
    SELECT EXISTS (
        SELECT FROM public.payment p
        JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
        WHERE p.payment_session_id = session_id AND p.deleted_at IS NULL
    ) INTO has_captured_payment;

    IF has_captured_payment THEN
        RETURN false;
    END IF;

    -- Check if payment is canceled (can replace)
    SELECT EXISTS (
        SELECT FROM public.payment p
        WHERE p.payment_session_id = session_id AND p.deleted_at IS NULL
          AND p.canceled_at IS NOT NULL
    ) INTO has_canceled_payment;

    IF has_canceled_payment THEN
        RETURN true;
    END IF;

    -- Check if fully refunded (can replace)
    SELECT EXISTS (
        SELECT FROM public.payment p
        CROSS JOIN LATERAL (
            SELECT coalesce(sum(c.amount), 0) AS captured_total
            FROM public.capture c WHERE c.payment_id = p.id AND c.deleted_at IS NULL
        ) captured
        CROSS JOIN LATERAL (
            SELECT coalesce(sum(r.amount), 0) AS refunded_total
            FROM public.refund r WHERE r.payment_id = p.id AND r.deleted_at IS NULL
              AND r.status IN ('succeeded', 'pending')
        ) refunded
        WHERE p.payment_session_id = session_id AND p.deleted_at IS NULL
          AND captured.captured_total > 0
          AND refunded.refunded_total >= captured.captured_total
    ) INTO is_fully_refunded;

    RETURN is_fully_refunded;
END;
$$;

-- ============================================================================
-- Grants
-- ============================================================================

REVOKE EXECUTE ON FUNCTION
    shop.p08_check_capture_create_permission(text,text),
    shop.p08_cart_region(text),
    shop.p08_order_region(text),
    shop.p08_validate_provider_for_region(text,text,bool),
    shop.p08_link_session_to_holder(text,text),
    shop.p08_can_replace_session(text)
FROM PUBLIC;
