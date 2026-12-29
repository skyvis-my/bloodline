BEGIN;

CREATE SCHEMA provider_payment;

CREATE TABLE provider_payment.outbox (
    id text PRIMARY KEY,
    operation text NOT NULL CHECK (operation IN ('capture', 'refund')),
    tenant text NOT NULL,
    actor text NOT NULL,
    order_id text NOT NULL,
    collection_id text NOT NULL,
    session_id text NOT NULL,
    amount numeric NOT NULL CHECK (amount > 0 AND amount * 100 <= 9223372036854775807),
    payload jsonb NOT NULL,
    state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'succeeded', 'failed')),
    attempts bigint NOT NULL DEFAULT 0,
    adapter_kind text CHECK (adapter_kind IN ('generic', 'stripe')),
    first_attempt_at timestamptz,
    last_status integer,
    lease uuid,
    available_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX payment_due ON provider_payment.outbox (available_at, id) WHERE state = 'pending';
CREATE UNIQUE INDEX capture_intent ON provider_payment.outbox (session_id) WHERE operation = 'capture';

-- Enable only after the operator configures the worker for an idempotent provider.
CREATE FUNCTION provider_payment.enable() RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    INSERT INTO public.payment_provider (id) VALUES ('pp_external')
    ON CONFLICT (id) DO UPDATE SET is_enabled = true, deleted_at = NULL, updated_at = now();
    INSERT INTO public.region_payment_provider (region_id, payment_provider_id, id)
    VALUES ('reg_us', 'pp_external', 'rpp_us_external')
    ON CONFLICT (region_id, payment_provider_id) DO UPDATE SET deleted_at = NULL, updated_at = now();
$$;

CREATE FUNCTION provider_payment.enqueue(op text, intent_id text, t text, who text, ord text,
    col text, sess text, major numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    INSERT INTO provider_payment.outbox
        (id, operation, tenant, actor, order_id, collection_id, session_id, amount, adapter_kind, payload)
    SELECT intent_id, op, t, who, ord, col, sess, major,
        CASE WHEN op = 'refund' THEN (
            SELECT q.adapter_kind FROM provider_payment.outbox q
            WHERE q.session_id = sess AND q.operation = 'capture' AND q.state = 'succeeded') END,
        jsonb_build_object('operation', op, 'tenant', t, 'order_id', ord, 'session_id', sess,
            'payment_reference', s.context->>'payment_reference', 'amount_minor', trim_scale(major * 100),
            'currency', s.currency_code)
    FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id AND c.deleted_at IS NULL
    JOIN public.order_payment_collection link ON link.payment_collection_id = c.id
        AND link.order_id = ord AND link.deleted_at IS NULL
    WHERE s.id = sess AND c.id = col AND c.metadata->>'tenant' = t AND c.metadata->>'cart_id' = ord
      AND s.provider_id = 'pp_external' AND s.deleted_at IS NULL
      AND s.context->>'payment_reference' COLLATE "C" ~ '^[A-Za-z0-9_-]{1,128}$'
      AND ((op = 'capture' AND s.status = 'pending' AND s.amount = major
            AND EXISTS (SELECT FROM public.payment_provider p
                WHERE p.id = s.provider_id AND p.is_enabled AND p.deleted_at IS NULL))
           OR (op = 'refund' AND EXISTS (
               SELECT FROM public.payment p JOIN public.refund r ON r.payment_id = p.id
               WHERE p.payment_session_id = sess AND p.payment_collection_id = col AND p.deleted_at IS NULL
                 AND r.id = intent_id AND r.amount = major AND r.status = 'pending' AND r.deleted_at IS NULL)));
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
END
$$;

-- The lease commits before the network call. Reclaims use the original document and intent ID.
CREATE FUNCTION provider_payment.take(kind text) RETURNS TABLE(
    intent_id text, lease_id text, document text, payment_collection_id text, first_attempt text,
    may_write text, capture_id text)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    WITH due AS (
        SELECT q.id FROM provider_payment.outbox q
        WHERE q.state = 'pending' AND q.available_at <= statement_timestamp()
          AND kind IN ('generic', 'stripe') AND (q.adapter_kind IS NULL OR q.adapter_kind = kind)
        ORDER BY q.available_at, q.id LIMIT 1 FOR UPDATE SKIP LOCKED
    )
    UPDATE provider_payment.outbox q SET
        attempts = q.attempts + 1, adapter_kind = kind,
        first_attempt_at = coalesce(q.first_attempt_at, statement_timestamp()),
        lease = gen_random_uuid(), available_at = clock_timestamp() + interval '30 seconds'
    FROM due WHERE due.id = q.id
    RETURNING q.id, q.lease::text, q.payload::text, q.collection_id, (q.attempts = 1)::text,
        (q.first_attempt_at > statement_timestamp() - interval '23 hours')::text,
        CASE WHEN q.operation = 'capture' THEN q.id ELSE coalesce((
            SELECT settled.id FROM provider_payment.outbox settled
            WHERE settled.session_id = q.session_id AND settled.operation = 'capture' AND settled.state = 'succeeded'), '') END
$$;

CREATE FUNCTION provider_payment.finish(intent_id text, lease_id uuid, status_code integer) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    q provider_payment.outbox;
    collected public.payment_collection;
    opened public.payment_session;
    saved public.refund;
    confirmed boolean := status_code IN (200, 204);
    declined boolean := status_code = 422;
BEGIN
    IF status_code IS NULL OR (status_code <> 0 AND status_code NOT BETWEEN 100 AND 599) THEN
        RETURN false;
    END IF;
    SELECT * INTO q FROM provider_payment.outbox
    WHERE id = intent_id AND state = 'pending' AND lease = lease_id AND available_at > clock_timestamp();
    IF NOT FOUND THEN RETURN false; END IF;

    IF NOT confirmed AND NOT declined THEN
        UPDATE provider_payment.outbox SET lease = NULL, last_status = status_code,
            available_at = clock_timestamp() +
                make_interval(secs => least(300, 1 << least(q.attempts, 9)::integer))
        WHERE id = q.id AND lease = lease_id AND state = 'pending' AND available_at > clock_timestamp();
        RETURN FOUND;
    END IF;

    -- Settlement follows the application's order, collection and session lock order.
    PERFORM FROM public."order" o WHERE o.id = q.order_id
        AND o.metadata->>'tenant' = q.tenant AND o.deleted_at IS NULL AND o.canceled_at IS NULL
        FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Missing active order for payment settlement'; END IF;
    SELECT * INTO STRICT collected FROM public.payment_collection c
    WHERE c.id = q.collection_id AND c.metadata->>'tenant' = q.tenant AND c.deleted_at IS NULL FOR UPDATE;
    SELECT * INTO STRICT opened FROM public.payment_session s
    WHERE s.id = q.session_id AND s.payment_collection_id = collected.id AND s.provider_id = 'pp_external'
      AND s.deleted_at IS NULL FOR UPDATE;
    PERFORM FROM provider_payment.outbox WHERE id = q.id AND lease = lease_id AND state = 'pending'
        AND available_at > clock_timestamp() FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;

    IF q.operation = 'capture' THEN
        IF opened.status <> 'pending_authorization' OR collected.amount <> q.amount THEN
            RAISE EXCEPTION 'Capture intent no longer matches the payment collection';
        END IF;
        IF confirmed THEN
            PERFORM shop.record_capture(q.order_id, q.actor, collected, opened, q.id);
        ELSE
            UPDATE public.payment_session SET status = 'error', updated_at = now() WHERE id = opened.id;
        END IF;
    ELSE
        UPDATE public.refund r SET status = CASE WHEN confirmed THEN 'succeeded' ELSE 'failed' END, updated_at = now()
        FROM public.payment p
        WHERE r.id = q.id AND r.status = 'pending' AND r.deleted_at IS NULL AND r.amount = q.amount
          AND p.id = r.payment_id AND p.payment_session_id = q.session_id AND p.payment_collection_id = q.collection_id
        RETURNING r.* INTO STRICT saved;
        IF confirmed THEN PERFORM shop.record_refund(q.order_id, collected, saved); END IF;
    END IF;

    UPDATE provider_payment.outbox SET state = CASE WHEN confirmed THEN 'succeeded' ELSE 'failed' END,
        lease = NULL, last_status = status_code WHERE id = q.id;
    RETURN true;
END
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA provider_payment FROM PUBLIC;
GRANT USAGE ON SCHEMA provider_payment TO shop, shop_worker;
GRANT EXECUTE ON FUNCTION provider_payment.enqueue(text,text,text,text,text,text,text,numeric) TO shop;
GRANT EXECUTE ON FUNCTION provider_payment.take(text), provider_payment.finish(text,uuid,integer) TO shop_worker;

COMMIT;
