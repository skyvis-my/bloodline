-- P11 After-Sales: Enhanced READ paths for returns, claims, exchanges, refunds, order edits, order changes
-- Adds pagination, counts, field selection, and proper response envelopes matching Medusa 2.25.6

-- ============================================================================
-- Returns: Enhanced list with pagination and count
-- ============================================================================

CREATE FUNCTION shop.p11_return_document_enhanced(entry public.return, include_actions boolean DEFAULT true)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', entry.id,
        'order_id', entry.order_id,
        'status', shop.admin_return_status(entry),
        'reason', entry.metadata->>'reason',
        'version', coalesce((entry.metadata->>'admin_version')::integer, 1),
        'created_at', entry.created_at,
        'updated_at', entry.updated_at,
        'approved_at', entry.metadata->'approved_at',
        'received_at', entry.received_at,
        'canceled_at', entry.canceled_at,
        'requested_at', entry.requested_at,
        'location_id', entry.location_id,
        'no_notification', entry.no_notification,
        'metadata', entry.metadata->'details'->'metadata',
        'details', coalesce(entry.metadata->'details', '{}'::jsonb)
            || CASE WHEN entry.metadata ? 'receipt' THEN jsonb_build_object('receipt', entry.metadata->'receipt')
                    ELSE '{}'::jsonb END,
        'actions', CASE WHEN include_actions THEN shop.admin_return_actions(entry.id) ELSE '[]'::jsonb END
    );
$$;

CREATE FUNCTION shop.p11_api_get_returns_paginated(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 50;
    page_offset integer := 0;
    total_count bigint;
    result jsonb;
BEGIN
    -- Parse pagination from body (Medusa uses query params, but our handler passes them in body)
    IF body ? 'limit' AND jsonb_typeof(body->'limit') = 'number' THEN
        page_limit := LEAST(GREATEST((body->>'limit')::integer, 1), 100);
    END IF;
    IF body ? 'offset' AND jsonb_typeof(body->'offset') = 'number' THEN
        page_offset := GREATEST((body->>'offset')::integer, 0);
    END IF;

    -- Get total count
    SELECT count(*) INTO total_count
    FROM public.return r
    JOIN public."order" o ON o.id = r.order_id AND o.metadata->>'tenant' = t
        AND o.deleted_at IS NULL AND NOT o.is_draft_order
    WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL;

    -- Get paginated results
    SELECT jsonb_build_object(
        'returns', coalesce(jsonb_agg(shop.p11_return_document_enhanced(page.entry) ORDER BY page.created_at DESC, page.id DESC), '[]'::jsonb),
        'count', total_count,
        'limit', page_limit,
        'offset', page_offset
    ) INTO result
    FROM (
        SELECT r AS entry, r.created_at, r.id FROM public.return r
        JOIN public."order" o ON o.id = r.order_id AND o.metadata->>'tenant' = t
            AND o.deleted_at IS NULL AND NOT o.is_draft_order
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
        ORDER BY r.created_at DESC, r.id DESC
        LIMIT page_limit OFFSET page_offset
    ) page;

    RETURN COALESCE(result, jsonb_build_object('returns', '[]'::jsonb, 'count', 0, 'limit', page_limit, 'offset', page_offset));
END;
$$;

-- ============================================================================
-- Claims: Enhanced document with all Medusa fields
-- ============================================================================

CREATE FUNCTION shop.p11_claim_document_enhanced(claim public.order_claim, change public.order_change, currency text, include_actions boolean DEFAULT true)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', claim.id,
        'order_id', claim.order_id,
        'type', CASE claim.type WHEN 'replace' THEN 'fulfillment' ELSE claim.type::text END,
        'kind', CASE claim.type WHEN 'replace' THEN 'fulfillment' ELSE claim.type::text END,
        'amount', coalesce(claim.metadata->'amount', to_jsonb(trim_scale(claim.refund_amount * 100)), '0'::jsonb),
        'currency', currency,
        'note', claim.metadata->>'note',
        'created_at', claim.created_at,
        'updated_at', claim.updated_at,
        'canceled_at', claim.canceled_at,
        'requested_at', change.requested_at,
        'confirmed_at', change.confirmed_at,
        'display_id', claim.id,
        'order_version', claim.order_version,
        'refund_amount', claim.refund_amount,
        'version', claim.metadata->'version',
        'status', CASE change.status
            WHEN 'pending' THEN 'draft'
            WHEN 'canceled' THEN CASE WHEN claim.canceled_at IS NULL THEN 'withdrawn' ELSE 'cancelled' END
            ELSE change.status
        END,
        'additional_items', coalesce((
            SELECT count(*) FROM public.order_change_action a
            WHERE a.claim_id = claim.id AND a.action = 'ITEM_ADD' AND a.deleted_at IS NULL
        ), 0),
        'claim_items', coalesce((
            SELECT count(*) FROM public.order_change_action a
            WHERE a.claim_id = claim.id AND a.action IN ('CLAIM_ITEM_ADD', 'ITEM_ADD') AND a.details->>'type' = 'claim' AND a.deleted_at IS NULL
        ), 0),
        'return_id', change.return_id,
        'actions', CASE WHEN include_actions THEN (
            SELECT coalesce(jsonb_agg(a.details || jsonb_build_object('id', a.id, 'type', a.action)
                ORDER BY a.ordering, a.id), '[]'::jsonb)
            FROM public.order_change_action a
            WHERE a.order_change_id = change.id AND a.claim_id = claim.id AND a.deleted_at IS NULL
        ) ELSE '[]'::jsonb END
    );
$$;

CREATE FUNCTION shop.p11_api_claims_list_paginated(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 50;
    page_offset integer := 0;
    total_count bigint;
    result jsonb;
BEGIN
    IF body ? 'limit' AND jsonb_typeof(body->'limit') = 'number' THEN
        page_limit := LEAST(GREATEST((body->>'limit')::integer, 1), 100);
    END IF;
    IF body ? 'offset' AND jsonb_typeof(body->'offset') = 'number' THEN
        page_offset := GREATEST((body->>'offset')::integer, 0);
    END IF;

    SELECT count(*) INTO total_count
    FROM public.order_claim c
    JOIN public."order" o ON o.id = c.order_id
        AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    JOIN public.order_change ch ON ch.claim_id = c.id AND ch.order_id = o.id
        AND ch.change_type = 'claim' AND ch.metadata->>'tenant' = t AND ch.deleted_at IS NULL
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL;

    SELECT jsonb_build_object(
        'claims', coalesce(jsonb_agg(entry.document ORDER BY entry.created_at DESC, entry.id DESC), '[]'::jsonb),
        'count', total_count,
        'limit', page_limit,
        'offset', page_offset
    ) INTO result
    FROM (
        SELECT c.id, c.created_at, shop.p11_claim_document_enhanced(c, ch, o.currency_code, false) AS document
        FROM public.order_claim c
        JOIN public."order" o ON o.id = c.order_id
            AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
        JOIN public.order_change ch ON ch.claim_id = c.id AND ch.order_id = o.id
            AND ch.change_type = 'claim' AND ch.metadata->>'tenant' = t AND ch.deleted_at IS NULL
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        ORDER BY c.created_at DESC, c.id DESC
        LIMIT page_limit OFFSET page_offset
    ) entry;

    RETURN COALESCE(result, jsonb_build_object('claims', '[]'::jsonb, 'count', 0, 'limit', page_limit, 'offset', page_offset));
END;
$$;

-- ============================================================================
-- Exchanges: Enhanced document with all Medusa fields
-- ============================================================================

CREATE FUNCTION shop.p11_exchange_document_enhanced(entry public.order_exchange, change public.order_change, include_actions boolean DEFAULT true)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', entry.id,
        'order_id', entry.order_id,
        'created_at', entry.created_at,
        'updated_at', entry.updated_at,
        'canceled_at', change.canceled_at,
        'requested_at', change.requested_at,
        'confirmed_at', change.confirmed_at,
        'status', CASE change.status WHEN 'pending' THEN 'draft' WHEN 'declined' THEN 'withdrawn'
                                    WHEN 'canceled' THEN 'cancelled' ELSE change.status END,
        'version', coalesce((change.metadata->>'shop_version')::bigint, 1),
        'product_id', entry.metadata->'product_id',
        'replacement', entry.metadata->'replacement',
        'quantity', entry.metadata->'quantity',
        'note', entry.metadata->'note',
        'return_id', change.return_id,
        'additional_items', coalesce((
            SELECT count(*) FROM public.order_change_action a
            WHERE a.exchange_id = entry.id AND a.action = 'ITEM_ADD' AND a.deleted_at IS NULL
        ), 0),
        'actions', CASE WHEN include_actions THEN (
            SELECT coalesce(jsonb_agg(a.details ORDER BY a.ordering, a.id), '[]'::jsonb)
            FROM public.order_change_action a
            WHERE a.order_change_id = change.id AND a.order_id = entry.order_id AND a.exchange_id = entry.id
                AND a.deleted_at IS NULL
        ) ELSE '[]'::jsonb END
    );
$$;

CREATE FUNCTION shop.p11_api_exchanges_list_paginated(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 50;
    page_offset integer := 0;
    total_count bigint;
    result jsonb;
BEGIN
    IF body ? 'limit' AND jsonb_typeof(body->'limit') = 'number' THEN
        page_limit := LEAST(GREATEST((body->>'limit')::integer, 1), 100);
    END IF;
    IF body ? 'offset' AND jsonb_typeof(body->'offset') = 'number' THEN
        page_offset := GREATEST((body->>'offset')::integer, 0);
    END IF;

    SELECT count(*) INTO total_count
    FROM public.order_exchange e
    JOIN public."order" o ON o.id = e.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
        AND o.metadata->>'tenant' = t
    JOIN LATERAL (
        SELECT change.* FROM public.order_change change
        WHERE change.exchange_id = e.id AND change.order_id = o.id AND change.deleted_at IS NULL
        ORDER BY change.created_at DESC, change.id DESC LIMIT 1
    ) c ON true
    WHERE e.deleted_at IS NULL;

    SELECT jsonb_build_object(
        'exchanges', coalesce(jsonb_agg(entries.summary ORDER BY entries.created_at DESC, entries.id DESC), '[]'::jsonb),
        'count', total_count,
        'limit', page_limit,
        'offset', page_offset
    ) INTO result
    FROM (
        SELECT e.id, e.created_at, shop.p11_exchange_document_enhanced(e, c, false) AS summary
        FROM public.order_exchange e
        JOIN public."order" o ON o.id = e.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
            AND o.metadata->>'tenant' = t
        JOIN LATERAL (
            SELECT change.* FROM public.order_change change
            WHERE change.exchange_id = e.id AND change.order_id = o.id AND change.deleted_at IS NULL
            ORDER BY change.created_at DESC, change.id DESC LIMIT 1
        ) c ON true
        WHERE e.deleted_at IS NULL
        ORDER BY e.created_at DESC, e.id DESC
        LIMIT page_limit OFFSET page_offset
    ) entries;

    RETURN COALESCE(result, jsonb_build_object('exchanges', '[]'::jsonb, 'count', 0, 'limit', page_limit, 'offset', page_offset));
END;
$$;

-- ============================================================================
-- Order Edits: Enhanced list with pagination and count
-- ============================================================================

CREATE FUNCTION shop.p11_edit_document_enhanced(edit_id text, t text, include_actions boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'id', oc.id,
        'order_id', oc.order_id,
        'status', oc.status,
        'requested', oc.requested_at IS NOT NULL,
        'note', oc.metadata->>'note',
        'internal_note', oc.metadata->>'internal_note',
        'version', coalesce((oc.metadata->>'shop_version')::bigint, 1),
        'created_at', oc.created_at,
        'updated_at', oc.updated_at,
        'requested_at', oc.requested_at,
        'requested_by', oc.requested_by,
        'confirmed_at', oc.confirmed_at,
        'confirmed_by', oc.confirmed_by,
        'canceled_at', oc.canceled_at,
        'canceled_by', oc.canceled_by,
        'no_notification', oc.no_notification,
        'change_type', oc.change_type,
        'description', oc.description,
        'actions', CASE WHEN include_actions THEN (
            SELECT coalesce(jsonb_agg(a.details || jsonb_build_object('id', a.id, 'type', a.action)
                ORDER BY a.ordering, a.id), '[]'::jsonb)
            FROM public.order_change_action a
            WHERE a.order_change_id = oc.id AND a.deleted_at IS NULL
        ) ELSE '[]'::jsonb END
    ) INTO result
    FROM public.order_change oc
    WHERE oc.id = edit_id AND oc.metadata->>'tenant' = t AND oc.deleted_at IS NULL
        AND oc.change_type IN ('edit', 'return_request', 'claim', 'exchange');

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.p11_api_get_order_edits_paginated(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 50;
    page_offset integer := 0;
    total_count bigint;
    result jsonb;
BEGIN
    IF body ? 'limit' AND jsonb_typeof(body->'limit') = 'number' THEN
        page_limit := LEAST(GREATEST((body->>'limit')::integer, 1), 100);
    END IF;
    IF body ? 'offset' AND jsonb_typeof(body->'offset') = 'number' THEN
        page_offset := GREATEST((body->>'offset')::integer, 0);
    END IF;

    SELECT count(*) INTO total_count
    FROM public.order_change oc
    JOIN public."order" o ON o.id = oc.order_id AND o.metadata->>'tenant' = t
        AND o.deleted_at IS NULL AND NOT o.is_draft_order
    WHERE oc.metadata->>'tenant' = t AND oc.deleted_at IS NULL
        AND oc.change_type IN ('edit', 'return_request', 'claim', 'exchange');

    SELECT jsonb_build_object(
        'order_changes', coalesce(jsonb_agg(shop.p11_edit_document_enhanced(page.id, t, false) ORDER BY page.created_at DESC, page.id DESC), '[]'::jsonb),
        'count', total_count,
        'limit', page_limit,
        'offset', page_offset
    ) INTO result
    FROM (
        SELECT oc.id, oc.created_at FROM public.order_change oc
        JOIN public."order" o ON o.id = oc.order_id AND o.metadata->>'tenant' = t
            AND o.deleted_at IS NULL AND NOT o.is_draft_order
        WHERE oc.metadata->>'tenant' = t AND oc.deleted_at IS NULL
            AND oc.change_type IN ('edit', 'return_request', 'claim', 'exchange')
        ORDER BY oc.created_at DESC, oc.id DESC
        LIMIT page_limit OFFSET page_offset
    ) page;

    RETURN COALESCE(result, jsonb_build_object('order_changes', '[]'::jsonb, 'count', 0, 'limit', page_limit, 'offset', page_offset));
END;
$$;

-- ============================================================================
-- Order Changes: Enhanced GET with internal_note support
-- ============================================================================

CREATE FUNCTION shop.p11_api_get_order_changes_one_enhanced(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'order_change', jsonb_build_object(
            'id', oc.id,
            'order_id', oc.order_id,
            'status', oc.status,
            'change_type', oc.change_type,
            'description', oc.description,
            'internal_note', oc.metadata->>'internal_note',
            'no_notification', oc.no_notification,
            'created_at', oc.created_at,
            'updated_at', oc.updated_at,
            'requested_at', oc.requested_at,
            'requested_by', oc.requested_by,
            'confirmed_at', oc.confirmed_at,
            'confirmed_by', oc.confirmed_by,
            'canceled_at', oc.canceled_at,
            'canceled_by', oc.canceled_by,
            'version', oc.version,
            'return_id', oc.return_id,
            'claim_id', oc.claim_id,
            'exchange_id', oc.exchange_id,
            'actions', coalesce((
                SELECT jsonb_agg(a.details || jsonb_build_object('id', a.id, 'type', a.action)
                    ORDER BY a.ordering, a.id)
                FROM public.order_change_action a
                WHERE a.order_change_id = oc.id AND a.deleted_at IS NULL
            ), '[]'::jsonb)
        )
    ) INTO result
    FROM public.order_change oc
    JOIN public."order" o ON o.id = oc.order_id AND o.metadata->>'tenant' = t
        AND o.deleted_at IS NULL AND NOT o.is_draft_order
    WHERE oc.id = rid AND oc.metadata->>'tenant' = t AND oc.deleted_at IS NULL;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

-- ============================================================================
-- Return Reasons: Enhanced with Medusa-compatible format
-- ============================================================================

CREATE FUNCTION shop.p11_api_get_return_reasons_enhanced(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'return_reasons', coalesce(jsonb_agg(jsonb_build_object(
            'id', r.id,
            'value', r.value,
            'label', r.label,
            'description', r.description,
            'created_at', r.created_at,
            'updated_at', r.updated_at
        ) ORDER BY r.value), '[]'::jsonb),
        'count', count(*)
    )
    FROM public.return_reason r
    WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
$$;

-- ============================================================================
-- Refund Reasons: Already has count, ensure consistent format
-- ============================================================================

CREATE FUNCTION shop.p11_api_get_refund_reasons_enhanced(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'refund_reasons', coalesce(jsonb_agg(shop.refund_reason_json(r) ORDER BY r.code), '[]'::jsonb),
        'count', count(*)
    )
    FROM public.refund_reason r
    WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
$$;

-- Grant execute permissions to shop role
GRANT EXECUTE ON FUNCTION shop.p11_return_document_enhanced(public.return, boolean) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_get_returns_paginated(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_claim_document_enhanced(public.order_claim, public.order_change, text, boolean) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_claims_list_paginated(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_exchange_document_enhanced(public.order_exchange, public.order_change, boolean) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_exchanges_list_paginated(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_edit_document_enhanced(text, text, boolean) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_get_order_edits_paginated(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_get_order_changes_one_enhanced(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_get_return_reasons_enhanced(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p11_api_get_refund_reasons_enhanced(text,text,text,text,text,jsonb) TO shop;
