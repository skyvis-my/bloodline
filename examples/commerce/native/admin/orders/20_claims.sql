CREATE FUNCTION shop.claims_summary(claim public.order_claim, state text, currency text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', claim.id,
        'order_id', claim.order_id,
        'kind', CASE claim.type WHEN 'replace' THEN 'fulfillment' ELSE claim.type::text END,
        'amount', coalesce(claim.metadata->'amount', to_jsonb(trim_scale(claim.refund_amount * 100)), '0'::jsonb),
        'currency', currency,
        'note', claim.metadata->>'note',
        'created_at', claim.created_at,
        'version', claim.metadata->'version',
        'status', CASE state
            WHEN 'pending' THEN 'draft'
            WHEN 'canceled' THEN CASE WHEN claim.canceled_at IS NULL THEN 'withdrawn' ELSE 'cancelled' END
            ELSE state
        END
    );
$$;

CREATE FUNCTION shop.api_claims_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('claims',
        coalesce(jsonb_agg(entry.document ORDER BY entry.created_at DESC, entry.id DESC), '[]'::jsonb))
    FROM (
        SELECT c.id, c.created_at, shop.claims_summary(c, ch.status, o.currency_code) AS document
        FROM public.order_claim c
        JOIN public."order" o ON o.id = c.order_id
            AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
        JOIN public.order_change ch ON ch.claim_id = c.id AND ch.order_id = o.id
            AND ch.change_type = 'claim' AND ch.metadata->>'tenant' = t AND ch.deleted_at IS NULL
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        ORDER BY c.created_at DESC, c.id DESC
        LIMIT 100
    ) entry;
$$;

CREATE FUNCTION shop.api_claims_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'claim', shop.claims_summary(c, ch.status, o.currency_code) || jsonb_build_object('actions', a.actions),
        'order_preview', jsonb_build_object(
            'id', o.id,
            'currency_code', o.currency_code,
            'items', shop.order_document(o, true)->'items',
            'actions', a.actions
        )
    ) INTO result
    FROM public.order_claim c
    JOIN public."order" o ON o.id = c.order_id
        AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    JOIN public.order_change ch ON ch.claim_id = c.id AND ch.order_id = o.id
        AND ch.change_type = 'claim' AND ch.metadata->>'tenant' = t AND ch.deleted_at IS NULL
    CROSS JOIN LATERAL (
        SELECT coalesce(jsonb_agg(a.details || jsonb_build_object('id', a.id)
            ORDER BY a.ordering, a.id), '[]'::jsonb) AS actions
        FROM public.order_change_action a
        WHERE a.order_change_id = ch.id AND a.claim_id = c.id AND a.order_id = o.id AND a.deleted_at IS NULL
    ) a
    WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_claims_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    order_id text := body->>'order_id';
    kind text := body->>'kind';
    note text := body->>'note';
    amount numeric;
    refund_amount numeric;
    placed public."order";
    claim_id text := shop.uid('claim_');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['order_id', 'kind', 'amount', 'note'] <> '{}'::jsonb
        OR jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string' OR order_id !~ '^cart_[0-9a-f]{32}$'
        OR jsonb_typeof(body->'kind') IS DISTINCT FROM 'string' OR kind NOT IN ('refund', 'fulfillment')
        OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number' OR (body->>'amount') !~ '^[0-9]{1,19}$'
        OR jsonb_typeof(body->'note') IS DISTINCT FROM 'string' OR note !~ '[^[:space:]]'
        OR octet_length(note) > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
    amount := (body->>'amount')::numeric;
    IF amount > 9223372036854775807 OR (kind = 'refund' AND amount = 0) THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF (amount <= (placed.metadata->'quote'->>'total')::numeric) IS NOT TRUE THEN
        PERFORM shop.reject(409);
    END IF;

    IF kind = 'refund' THEN refund_amount := amount / 100; END IF;
    INSERT INTO public.order_claim (id, order_id, order_version, type, refund_amount, raw_refund_amount, metadata, created_by)
    VALUES (claim_id, placed.id, placed.version,
        (CASE kind WHEN 'fulfillment' THEN 'replace' ELSE 'refund' END)::public.order_claim_type_enum,
        refund_amount, shop.raw(refund_amount),
        jsonb_build_object('tenant', t, 'note', note, 'version', 1)
            || CASE WHEN kind = 'fulfillment' THEN jsonb_build_object('amount', amount) ELSE '{}'::jsonb END,
        who);

    INSERT INTO public.order_change (id, order_id, version, claim_id, status, change_type, metadata, created_by)
    VALUES (shop.uid('ordch_'), placed.id, placed.version, claim_id, 'pending', 'claim',
        jsonb_build_object('tenant', t), who);

    RETURN shop.api_claims_get(t, who, claim_id, '', '', '{}'::jsonb);
END;
$$;

-- Claim lifecycle and action edits acquire the same locks in order.
CREATE FUNCTION shop.claims_lock(t text, rid text)
RETURNS public.order_claim LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    claim public.order_claim;
    parent_id text;
BEGIN
    SELECT o.id INTO parent_id
    FROM public.order_claim c
    JOIN public."order" o ON o.id = c.order_id
        AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    WHERE c.id = rid AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT c.* INTO claim FROM public.order_claim c
    WHERE c.id = rid AND c.order_id = parent_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    FOR UPDATE OF c;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN claim;
END;
$$;

CREATE FUNCTION shop.claims_move(t text, who text, rid text, body jsonb, movement text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    claim public.order_claim;
    change public.order_change;
    expected integer := shop.orders_expected();
    revision integer;
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb OR expected IS NULL OR expected <= 0 THEN
        PERFORM shop.reject(400);
    END IF;

    claim := shop.claims_lock(t, rid);
    SELECT ch.* INTO change FROM public.order_change ch
    WHERE ch.claim_id = claim.id AND ch.order_id = claim.order_id AND ch.change_type = 'claim'
        AND ch.metadata->>'tenant' = t AND ch.deleted_at IS NULL
    FOR UPDATE OF ch;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    revision := (claim.metadata->>'version')::integer;
    IF revision IS DISTINCT FROM expected THEN PERFORM shop.reject(412); END IF;
    IF NOT (CASE movement
        WHEN 'request' THEN change.status = 'pending'
        WHEN 'withdraw' THEN change.status = 'pending'
        WHEN 'cancel' THEN change.status = 'requested'
        ELSE false
    END) THEN PERFORM shop.reject(409); END IF;

    UPDATE public.order_change ch
    SET status = CASE WHEN movement = 'request' THEN 'requested' ELSE 'canceled' END,
        requested_at = CASE WHEN movement = 'request' THEN now() ELSE ch.requested_at END,
        requested_by = CASE WHEN movement = 'request' THEN who ELSE ch.requested_by END,
        canceled_at = CASE WHEN movement <> 'request' THEN now() ELSE ch.canceled_at END,
        canceled_by = CASE WHEN movement <> 'request' THEN who ELSE ch.canceled_by END,
        updated_at = now()
    WHERE ch.id = change.id;

    UPDATE public.order_claim c
    SET metadata = jsonb_set(c.metadata, '{version}', to_jsonb(revision + 1)),
        canceled_at = CASE WHEN movement = 'cancel' THEN now() ELSE c.canceled_at END,
        updated_at = now()
    WHERE c.id = claim.id;

    RETURN shop.api_claims_get(t, who, rid, '', '', '{}'::jsonb);
END;
$$;

CREATE FUNCTION shop.api_claim_request(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claims_move(t, who, rid, body, 'request');
$$;

CREATE FUNCTION shop.api_claim_withdraw(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claims_move(t, who, rid, body, 'withdraw');
$$;

CREATE FUNCTION shop.api_claim_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.claims_move(t, who, rid, body, 'cancel');
$$;

GRANT SELECT, INSERT ON public.order_claim, public.order_change TO shop;
GRANT UPDATE (metadata, canceled_at, updated_at) ON public.order_claim TO shop;
GRANT UPDATE (status, requested_at, requested_by, canceled_at, canceled_by, updated_at) ON public.order_change TO shop;
GRANT SELECT ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_claim_display_id_seq TO shop;
