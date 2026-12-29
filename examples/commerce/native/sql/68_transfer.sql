CREATE FUNCTION shop.transfer_request(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    recipient text := body->>'to_subject';
    recipient_id text;
    offer jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR jsonb_typeof(body->'to_subject') IS DISTINCT FROM 'string'
       OR body - 'to_subject' <> '{}'::jsonb
       OR recipient COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
       OR recipient = who THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.metadata->>'subject' = who
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF placed.status = 'canceled' OR placed.metadata->>'status' = 'cancelled'
       OR placed.metadata->'transfer'->>'status' = 'pending' THEN
        PERFORM shop.reject(409);
    END IF;

    SELECT c.id INTO recipient_id FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = recipient
      AND c.has_account AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    offer := jsonb_build_object('order_id', rid, 'from_subject', who, 'to_subject', recipient,
        'status', 'pending', 'created_at', CURRENT_TIMESTAMP);
    UPDATE public."order" o SET
        metadata = placed.metadata || jsonb_build_object(
            'transfer', offer, 'transfer_customer_id', recipient_id),
        updated_at = CURRENT_TIMESTAMP
    WHERE o.id = rid;

    PERFORM shop.event(t, who, rid, 'transfer.requested');
    RETURN jsonb_build_object('transfer', offer);
END;
$$;

CREATE FUNCTION shop.transfer_resolve(t text, who text, rid text, body jsonb, next_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    offer jsonb;
    recipient_id text;
BEGIN
    IF coalesce(body, '{}'::jsonb) <> '{}'::jsonb
       OR (next_status IN ('accepted', 'declined', 'cancelled')) IS NOT TRUE THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND o.metadata->'transfer'->>'status' = 'pending'
      AND o.metadata->'transfer'->>'from_subject' = o.metadata->>'subject'
      AND o.metadata->'transfer'->>CASE WHEN next_status = 'cancelled'
                                      THEN 'from_subject' ELSE 'to_subject' END = who
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF next_status = 'accepted'
       AND (placed.status = 'canceled' OR placed.metadata->>'status' = 'cancelled') THEN
        PERFORM shop.reject(409);
    END IF;

    IF next_status IN ('accepted', 'declined') THEN
        SELECT c.id INTO recipient_id FROM public.customer c
        WHERE c.id = placed.metadata->>'transfer_customer_id'
          AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
          AND c.has_account AND c.deleted_at IS NULL
        FOR SHARE OF c;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;

    offer := placed.metadata->'transfer' || jsonb_build_object('status', next_status);
    placed.metadata := (placed.metadata - 'transfer_customer_id') ||
        jsonb_build_object('transfer', offer);
    IF next_status = 'accepted' THEN
        -- Cart and payment credentials remain scoped to the original buyer.
        placed.metadata := placed.metadata || jsonb_build_object('subject', who, 'payment_subject',
            coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject'));
        UPDATE public."order" o SET customer_id = recipient_id, metadata = placed.metadata,
            updated_at = CURRENT_TIMESTAMP WHERE o.id = rid;
    ELSE
        UPDATE public."order" o SET metadata = placed.metadata,
            updated_at = CURRENT_TIMESTAMP WHERE o.id = rid;
    END IF;

    PERFORM shop.event(t, who, rid, 'transfer.' || next_status);
    RETURN jsonb_build_object('transfer', offer);
END;
$$;

CREATE FUNCTION shop.transfer_accept(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.transfer_resolve(t, who, rid, body, 'accepted');
END;
$$;

CREATE FUNCTION shop.transfer_decline(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.transfer_resolve(t, who, rid, body, 'declined');
END;
$$;

CREATE FUNCTION shop.transfer_cancel(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.transfer_resolve(t, who, rid, body, 'cancelled');
END;
$$;
