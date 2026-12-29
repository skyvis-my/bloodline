BEGIN;

-- Only the trusted recovery operator may act on a failed execution. Take the order lock
-- first, as capture, dispatch and provider settlement do. Recheck the lease
-- after any wait, before touching either stock or money.
CREATE FUNCTION place_order.compensate(t text, who text, cart_id text, expected bigint, token uuid)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    run place_order.execution;
    external_charge record;
    refund_doc jsonb;
    next_revision bigint;
BEGIN
    PERFORM FROM public."order" o
    WHERE o.id = $3 AND o.metadata->>'tenant' = t
      AND coalesce(o.metadata->>'payment_subject', o.metadata->>'subject') = who
      AND o.metadata->>'status' = 'placed' AND o.canceled_at IS NULL
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    SELECT e.* INTO run FROM place_order.execution e
    WHERE e.tenant = t AND e.actor = who AND e.cart_id = $3 FOR UPDATE;
    IF NOT FOUND OR run.state <> 'failed' OR run.revision IS DISTINCT FROM expected
       OR token IS NULL OR run.lease IS DISTINCT FROM token
       OR (run.lease_until > clock_timestamp()) IS NOT TRUE THEN
        PERFORM shop.reject(409);
    END IF;

    -- A local failure cannot resolve an outstanding provider attempt or
    -- an active item dispatch. Never request a refund while either is open.
    IF EXISTS (SELECT FROM provider_payment.outbox q
               WHERE q.tenant = t AND q.order_id = $3 AND q.state = 'pending')
       OR EXISTS (SELECT FROM public.order_fulfillment l
                  JOIN public.fulfillment f ON f.id = l.fulfillment_id
                  WHERE l.order_id = $3 AND l.deleted_at IS NULL
                    AND f.deleted_at IS NULL AND f.canceled_at IS NULL)
       OR EXISTS (SELECT FROM place_order.transition a
                  WHERE a.execution_id = run.id AND a.outcome = 'unknown'
                    AND NOT EXISTS (SELECT FROM place_order.transition b
                        WHERE b.execution_id = a.execution_id AND b.step = a.step
                          AND b.effect_id = a.effect_id AND b.revision > a.revision
                          AND b.outcome IN ('confirmed', 'failed'))) THEN
        PERFORM shop.reject(409);
    END IF;

    next_revision := place_order.advance(t, who, $3, expected, 'compensation', 'created', token::text);
    FOR external_charge IN
        SELECT s.id, q.amount,
               (SELECT coalesce(sum(r.amount), 0) FROM public.refund r
                JOIN provider_payment.outbox evidence ON evidence.id = r.id
                WHERE r.payment_id = p.id AND r.deleted_at IS NULL AND r.status = 'succeeded'
                  AND evidence.operation = 'refund' AND evidence.state = 'succeeded'
                  AND evidence.tenant = t AND evidence.order_id = $3 AND evidence.session_id = s.id
                  AND evidence.collection_id = c.id AND evidence.amount = r.amount) AS returned
        FROM public.order_payment_collection l
        JOIN public.payment_collection c ON c.id = l.payment_collection_id
        JOIN public.payment_session s ON s.payment_collection_id = c.id
        JOIN public.payment p ON p.payment_session_id = s.id AND p.payment_collection_id = c.id
        JOIN public.capture cap ON cap.payment_id = p.id AND cap.deleted_at IS NULL
        JOIN provider_payment.outbox q ON q.id = cap.id AND q.amount = cap.amount
        WHERE l.order_id = $3 AND l.deleted_at IS NULL AND c.deleted_at IS NULL
          AND c.metadata @> jsonb_build_object('tenant', t, 'subject', who, 'cart_id', $3)
          AND s.provider_id = 'pp_external' AND s.deleted_at IS NULL AND p.deleted_at IS NULL
          AND q.tenant = t AND q.order_id = $3 AND q.session_id = s.id AND q.collection_id = c.id
          AND q.operation = 'capture' AND q.state = 'succeeded'
        ORDER BY c.id, s.id FOR UPDATE OF c, s, p
    LOOP
        IF external_charge.returned < external_charge.amount THEN
            -- Reuse the standard refund and its durable provider idempotency key.
            -- A later claim can cancel only after positive settlement evidence.
            SELECT document INTO STRICT refund_doc FROM shop.refund(t, who, external_charge.id,
                '{"reason":"PlaceOrder compensation"}');
            RETURN place_order.advance(t, who, $3, next_revision, 'refund', 'created',
                                       refund_doc #>> '{refund,id}');
        ELSIF external_charge.returned <> external_charge.amount THEN
            PERFORM shop.reject(409);
        END IF;
        UPDATE public.payment_session SET status = 'canceled', updated_at = now()
        WHERE id = external_charge.id;
    END LOOP;

    PERFORM shop.fulfill(t, who, $3, '{"status":"cancelled"}');
    RETURN place_order.advance(t, who, $3, next_revision, 'compensation', 'confirmed', token::text);
END;
$$;

REVOKE ALL ON FUNCTION place_order.compensate(text,text,text,bigint,uuid) FROM PUBLIC;

-- Narrow entry points for an explicitly provisioned recovery login. A read
-- cannot transfer ownership. The later claim and compensation recheck it.
CREATE FUNCTION place_order.recovery_state(t text, who text, cart_id text, expected bigint)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT coalesce((
        SELECT CASE
            WHEN e.state IN ('unknown','waiting') OR EXISTS (
                SELECT FROM provider_payment.outbox q
                WHERE q.tenant = $1 AND q.order_id = $3 AND q.state = 'pending'
            ) THEN 'unknown'
            WHEN e.lease_until > statement_timestamp() OR NOT EXISTS (
                SELECT FROM public."order" o WHERE o.id = $3 AND o.metadata->>'tenant' = $1
                    AND o.canceled_at IS NULL AND o.deleted_at IS NULL
            ) THEN 'unavailable'
            ELSE e.state END
        FROM place_order.execution e
        WHERE e.tenant = $1 AND e.actor = $2 AND e.cart_id = $3 AND e.revision = $4
    ), 'unavailable')
$$;

CREATE FUNCTION place_order.finish_recovery(t text, who text, cart_id text, expected bigint, token uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    current_revision bigint;
    result text;
BEGIN
    current_revision := place_order.compensate(t, who, $3, expected, token);
    SELECT e.state INTO STRICT result FROM place_order.execution e
    WHERE e.tenant = t AND e.actor = who AND e.cart_id = $3 AND e.revision = current_revision;
    IF result NOT IN ('waiting','compensated') THEN PERFORM shop.reject(409); END IF;
    RETURN result;
END
$$;
REVOKE ALL ON FUNCTION place_order.recovery_state(text,text,text,bigint),
    place_order.finish_recovery(text,text,text,bigint,uuid) FROM PUBLIC;
COMMIT;
