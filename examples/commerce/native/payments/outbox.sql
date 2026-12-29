BEGIN;

CREATE SCHEMA provider_payment;

CREATE TABLE provider_payment.outbox (
    id text PRIMARY KEY,
    operation text NOT NULL CHECK (operation IN ('authorize', 'capture', 'refund')),
    tenant text NOT NULL,
    actor text NOT NULL,
    order_id text NOT NULL,
    collection_id text NOT NULL,
    session_id text NOT NULL,
    amount numeric NOT NULL CHECK (amount > 0 AND amount * 100 <= 9223372036854775807),
    payload jsonb NOT NULL,
    CONSTRAINT payment_operation_matches_payload CHECK (payload->'operation' IS NOT DISTINCT FROM to_jsonb(operation)),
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
CREATE UNIQUE INDEX authorization_intent ON provider_payment.outbox (session_id) WHERE operation = 'authorize';
CREATE INDEX authorization_holds ON provider_payment.outbox (order_id)
    WHERE operation = 'authorize' AND attempts > 0 AND state IN ('pending', 'succeeded');

CREATE TABLE provider_payment.stripe_authorization (enabled boolean PRIMARY KEY CHECK (enabled));

-- Enable only after the operator configures the worker for an idempotent provider.
CREATE FUNCTION provider_payment.enable(kind text DEFAULT 'generic') RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF kind IS NULL OR kind NOT IN ('generic', 'stripe') THEN
        RAISE EXCEPTION 'Unknown payment adapter';
    END IF;
    INSERT INTO public.payment_provider (id) VALUES ('pp_external')
    ON CONFLICT (id) DO UPDATE SET is_enabled = true, deleted_at = NULL, updated_at = now();
    INSERT INTO public.region_payment_provider (region_id, payment_provider_id, id)
    VALUES ('reg_us', 'pp_external', 'rpp_us_external')
    ON CONFLICT (region_id, payment_provider_id) DO UPDATE SET deleted_at = NULL, updated_at = now();
    IF kind = 'stripe' THEN
        INSERT INTO provider_payment.stripe_authorization (enabled) VALUES (true) ON CONFLICT DO NOTHING;
    ELSE
        DELETE FROM provider_payment.stripe_authorization;
    END IF;
END
$$;

CREATE FUNCTION provider_payment.authorize(t text, who text, cart_id text, col text, sess text,
    payment_method text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM provider_payment.stripe_authorization) THEN
        PERFORM shop.reject(409);
    END IF;
    IF payment_method IS NULL OR payment_method COLLATE "C" !~ '^pm_[A-Za-z0-9_]{1,125}$' THEN
        PERFORM shop.reject(400);
    END IF;

    IF EXISTS (SELECT FROM provider_payment.outbox q WHERE q.operation = 'authorize' AND q.session_id = sess
        AND q.collection_id = col AND q.tenant = t AND q.actor = who AND q.order_id = cart_id
        AND q.payload->>'payment_method' = payment_method) THEN
        RETURN;
    END IF;

    INSERT INTO provider_payment.outbox
        (id, operation, tenant, actor, order_id, collection_id, session_id, amount, adapter_kind, payload)
    SELECT shop.uid('payauth_'), 'authorize', t, who, cart_id, col, sess, s.amount, 'stripe',
        jsonb_build_object('operation', 'authorize', 'tenant', t, 'order_id', cart_id, 'session_id', sess,
            'payment_method', payment_method, 'amount_minor', trim_scale(s.amount * 100), 'currency', s.currency_code)
    FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id AND c.deleted_at IS NULL
    WHERE s.id = sess AND c.id = col AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.metadata->>'cart_id' = cart_id AND s.provider_id = 'pp_external' AND s.deleted_at IS NULL
      AND s.context->>'adapter_kind' = 'stripe' AND s.status = 'pending_authorization'
      AND c.amount = s.amount AND c.currency_code = s.currency_code AND s.currency_code IN ('usd', 'cad')
      AND s.amount * 100 BETWEEN 1 AND 99999999 AND trunc(s.amount * 100) = s.amount * 100
    ON CONFLICT (session_id) WHERE operation = 'authorize' DO NOTHING;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
END
$$;

CREATE FUNCTION provider_payment.require_authorized(t text, who text, cart_id text, version numeric) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        SELECT FROM public.cart_payment_collection link
        JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        JOIN public.payment_session s ON s.payment_collection_id = c.id AND s.deleted_at IS NULL
        WHERE link.cart_id = require_authorized.cart_id AND link.deleted_at IS NULL
          AND c.metadata @> jsonb_build_object('tenant', t, 'subject', who, 'cart_id', require_authorized.cart_id,
                                               'version', require_authorized.version)
          AND s.provider_id = 'pp_external' AND s.context->>'adapter_kind' = 'stripe'
          AND s.status <> 'authorized'
    ) THEN
        PERFORM shop.reject(409);
    END IF;
END
$$;

-- Call with the affected carts locked. A claim takes the same cart lock
-- before recording its first attempt.
CREATE FUNCTION provider_payment.protect_authorization_quote(t text, cart_ids text[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        SELECT FROM provider_payment.outbox q
        WHERE q.order_id = ANY(cart_ids) AND q.tenant = t
          AND q.operation = 'authorize' AND q.attempts > 0 AND q.state IN ('pending', 'succeeded')
    ) THEN
        PERFORM shop.reject(409);
    END IF;
END
$$;

CREATE FUNCTION provider_payment.authorization_is_current(q provider_payment.outbox, held public.cart)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT held.id IS NOT NULL AND held.completed_at IS NULL AND held.deleted_at IS NULL
      AND EXISTS (
        SELECT FROM public.cart_payment_collection link
        JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        JOIN public.payment_session s ON s.payment_collection_id = c.id AND s.deleted_at IS NULL
        WHERE link.cart_id = held.id AND link.deleted_at IS NULL AND c.id = q.collection_id AND s.id = q.session_id
          AND held.metadata->>'tenant' = q.tenant AND held.metadata->>'subject' = q.actor
          AND c.metadata @> jsonb_build_object('tenant', q.tenant, 'subject', q.actor, 'cart_id', held.id,
                                               'version', held.metadata->'version')
          AND s.provider_id = 'pp_external' AND s.context->>'adapter_kind' = 'stripe'
          AND s.status = 'pending_authorization'
          AND c.amount = q.amount AND s.amount = q.amount
          AND to_jsonb(q.amount * 100) = held.metadata#>'{quote,total}'
          AND s.currency_code = c.currency_code AND c.currency_code = held.currency_code
          AND c.currency_code = held.metadata#>>'{quote,currency}' AND c.currency_code = q.payload->>'currency'
    )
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
            WHERE q.session_id = sess AND q.operation = 'capture' AND q.state = 'succeeded')
        ELSE s.context->>'adapter_kind' END,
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
      AND ((op = 'capture' AND (s.status = 'pending' OR
               (s.status = 'authorized' AND s.context->>'adapter_kind' = 'stripe')) AND s.amount = major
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
    may_write text, capture_id text, operation text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    candidate record;
    job provider_payment.outbox;
    held public.cart;
BEGIN
    FOR candidate IN
        SELECT q.id, q.order_id, q.operation FROM provider_payment.outbox q
        WHERE q.state = 'pending' AND q.available_at <= statement_timestamp()
          AND kind IN ('generic', 'stripe') AND (q.adapter_kind IS NULL OR q.adapter_kind = kind)
        ORDER BY q.available_at, q.id
    LOOP
        IF candidate.operation = 'authorize' THEN
            SELECT c.* INTO held FROM public.cart c WHERE c.id = candidate.order_id FOR UPDATE SKIP LOCKED;
            IF NOT FOUND AND EXISTS (SELECT FROM public.cart c WHERE c.id = candidate.order_id) THEN
                CONTINUE;
            END IF;
        END IF;

        SELECT q.* INTO job FROM provider_payment.outbox q
        WHERE q.id = candidate.id AND q.state = 'pending' AND q.available_at <= statement_timestamp()
          AND (q.adapter_kind IS NULL OR q.adapter_kind = kind)
        FOR UPDATE SKIP LOCKED;
        IF NOT FOUND THEN CONTINUE; END IF;

        IF job.operation = 'authorize' AND NOT provider_payment.authorization_is_current(job, held) THEN
            IF job.attempts = 0 THEN
                UPDATE provider_payment.outbox SET state = 'failed', lease = NULL, last_status = 409 WHERE id = job.id;
            ELSE
                -- An earlier request may have created a hold. Keep the intent
                -- pending for reconciliation without contacting the provider.
                UPDATE provider_payment.outbox SET lease = NULL, available_at = clock_timestamp() + interval '5 minutes'
                WHERE id = job.id;
            END IF;
            CONTINUE;
        END IF;

        RETURN QUERY UPDATE provider_payment.outbox q SET
            attempts = q.attempts + 1, adapter_kind = kind,
            first_attempt_at = coalesce(q.first_attempt_at, statement_timestamp()),
            lease = gen_random_uuid(), available_at = clock_timestamp() + interval '30 seconds'
        WHERE q.id = job.id
        RETURNING q.id, q.lease::text, q.payload::text, q.collection_id, (q.attempts = 1)::text,
            (q.first_attempt_at > statement_timestamp() - interval '23 hours')::text,
            CASE WHEN q.operation = 'capture' THEN q.id ELSE coalesce((
                SELECT settled.id FROM provider_payment.outbox settled
                WHERE settled.session_id = q.session_id AND settled.operation = 'capture'
                  AND settled.state = 'succeeded'), '') END,
            q.operation;
        RETURN;
    END LOOP;
END
$$;

CREATE FUNCTION provider_payment.finish(intent_id text, lease_id uuid, status_code integer,
    payment_reference text DEFAULT NULL) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    q provider_payment.outbox;
    held public.cart;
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

    IF q.operation = 'authorize' AND confirmed
       AND (payment_reference IS NULL OR payment_reference COLLATE "C" !~ '^pi_[A-Za-z0-9]{1,125}$') THEN
        RETURN false;
    ELSIF payment_reference IS NOT NULL AND (q.operation <> 'authorize' OR NOT confirmed) THEN
        RETURN false;
    END IF;

    IF NOT confirmed AND NOT declined THEN
        UPDATE provider_payment.outbox SET lease = NULL, last_status = status_code,
            available_at = clock_timestamp() +
                make_interval(secs => least(300, 1 << least(q.attempts, 9)::integer))
        WHERE id = q.id AND lease = lease_id AND state = 'pending' AND available_at > clock_timestamp();
        RETURN FOUND;
    END IF;

    -- Authorization starts before order placement. Follow the application's cart
    -- or order lock before locking the collection and session.
    IF q.operation = 'authorize' THEN
        SELECT c.* INTO held FROM public.cart c WHERE c.id = q.order_id
          AND c.metadata->>'tenant' = q.tenant AND c.metadata->>'subject' = q.actor FOR UPDATE;
    ELSE
        PERFORM FROM public."order" o WHERE o.id = q.order_id
            AND o.metadata->>'tenant' = q.tenant AND o.deleted_at IS NULL AND o.canceled_at IS NULL
            FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Missing cart or active order for payment settlement'; END IF;
    SELECT * INTO STRICT collected FROM public.payment_collection c
    WHERE c.id = q.collection_id AND c.metadata->>'tenant' = q.tenant AND c.deleted_at IS NULL FOR UPDATE;
    SELECT * INTO STRICT opened FROM public.payment_session s
    WHERE s.id = q.session_id AND s.payment_collection_id = collected.id AND s.provider_id = 'pp_external'
      AND s.deleted_at IS NULL FOR UPDATE;
    PERFORM FROM provider_payment.outbox WHERE id = q.id AND lease = lease_id AND state = 'pending'
        AND available_at > clock_timestamp() FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;

    IF q.operation = 'authorize' THEN
        IF NOT provider_payment.authorization_is_current(q, held) THEN
            RAISE EXCEPTION 'Authorization intent no longer matches the payment collection';
        END IF;
        IF confirmed THEN
            UPDATE public.payment_session SET status = 'authorized', authorized_at = now(), updated_at = now(),
                context = context || jsonb_build_object('payment_reference', payment_reference) WHERE id = opened.id;
            UPDATE public.payment_collection SET status = 'authorized', authorized_amount = q.amount,
                raw_authorized_amount = shop.raw(q.amount), updated_at = now() WHERE id = collected.id;
        ELSE
            UPDATE public.payment_session SET status = 'error', updated_at = now() WHERE id = opened.id;
        END IF;
    ELSIF q.operation = 'capture' THEN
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
GRANT EXECUTE ON FUNCTION provider_payment.authorize(text,text,text,text,text,text),
    provider_payment.require_authorized(text,text,text,numeric),
    provider_payment.protect_authorization_quote(text,text[]) TO shop;
GRANT EXECUTE ON FUNCTION provider_payment.take(text), provider_payment.finish(text,uuid,integer,text) TO shop_worker;

COMMIT;
