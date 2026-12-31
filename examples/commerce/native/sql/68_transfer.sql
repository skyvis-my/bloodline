CREATE FUNCTION shop.transfer_request(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    recipient text := body->>'to_subject';
    recipient_id text;
    offer jsonb;
    code text;
BEGIN
    IF body = '{}'::jsonb THEN
        SELECT o.* INTO placed FROM public."order" o
        WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
          AND NOT o.is_draft_order FOR UPDATE OF o;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF EXISTS (SELECT FROM public.customer c WHERE c.id = placed.customer_id AND c.has_account
            AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t) THEN
            RAISE SQLSTATE 'BC435';
        END IF;
        SELECT c.id INTO recipient_id FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
          AND c.has_account AND c.deleted_at IS NULL FOR SHARE OF c;
        IF NOT FOUND OR nullif(placed.email,'') IS NULL THEN PERFORM shop.reject(404); END IF;
        PERFORM shop.owner_offer(t, recipient_id, rid, jsonb_build_object('customer_id',recipient_id), false);
        code := shop.uid('') || shop.uid('');
        UPDATE public."order" o SET metadata = o.metadata || jsonb_build_object(
            'guest_approval', encode(sha256(convert_to(code,'UTF8')),'hex'))
        WHERE o.id = rid RETURNING o.* INTO placed;
        -- The approval credential goes only to the original guest's delivery channel.
        PERFORM critical.queue_guest_approval(t, rid, code);
        RETURN jsonb_build_object('order',jsonb_build_object('id',rid,'email',placed.email,
            'customer_id',placed.customer_id));
    END IF;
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
      AND (NOT (o.metadata ? 'guest_approval') OR next_status = 'cancelled')
      AND o.metadata->'transfer'->>CASE WHEN next_status = 'cancelled' AND NOT (o.metadata ? 'guest_approval')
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
    placed.metadata := (placed.metadata - ARRAY['transfer_customer_id','guest_approval']) ||
        jsonb_build_object('transfer', offer);
    IF next_status = 'accepted' THEN
        -- Cart and payment credentials remain scoped to the original buyer.
        placed.metadata := placed.metadata || jsonb_build_object('subject', who, 'payment_subject',
            coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject'));
        UPDATE public."order" o SET customer_id = recipient_id, metadata = placed.metadata,
            updated_at = CURRENT_TIMESTAMP WHERE o.id = rid RETURNING o.* INTO placed;
    ELSE
        UPDATE public."order" o SET metadata = placed.metadata,
            updated_at = CURRENT_TIMESTAMP WHERE o.id = rid RETURNING o.* INTO placed;
    END IF;

    -- The record takes its terminal stamps from this row, so it must hold the resolve-time
    -- updated_at rather than the value read before the write.
    PERFORM shop.owner_transfer_record(placed, who);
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

-- Only the pending, order-bound credential identifies the tenant and recipient.
-- The order lock serializes approval, withdrawal and replay.
CREATE FUNCTION shop.resolve_guest_transfer(purpose text, rid text, payload text, outcome text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    body jsonb;
    code text;
BEGIN
    IF purpose <> 'transfer' OR outcome NOT IN ('accepted','declined')
       OR NOT critical.unique_fields(payload::json) THEN RETURN 'invalid-token'; END IF;
    body := payload::jsonb;
    code := body->>'token';
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - 'token' <> '{}'::jsonb
       OR jsonb_typeof(body->'token') IS DISTINCT FROM 'string'
       OR code COLLATE "C" !~ '^[0-9a-f]{64}$' THEN RETURN 'invalid-token'; END IF;
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND o.metadata->>'guest_approval' = encode(sha256(convert_to(code,'UTF8')),'hex')
      AND o.metadata#>>'{transfer,status}' = 'pending'
      AND (o.metadata#>>'{transfer,created_at}')::timestamptz > now() - interval '24 hours'
    FOR UPDATE OF o;
    IF NOT FOUND THEN RETURN 'invalid-token'; END IF;
    UPDATE public."order" SET metadata = metadata - 'guest_approval' WHERE id = rid;
    PERFORM shop.transfer_resolve(placed.metadata->>'tenant', placed.metadata#>>'{transfer,to_subject}',
        rid, '{}', outcome);
    RETURN (SELECT jsonb_build_object('order',jsonb_build_object('id',o.id,'email',o.email,
        'customer_id',o.customer_id))::text FROM public."order" o WHERE o.id = rid);
EXCEPTION WHEN SQLSTATE 'BC404' OR SQLSTATE 'BC409' OR invalid_text_representation THEN
    RETURN 'invalid-token';
END;
$$;
