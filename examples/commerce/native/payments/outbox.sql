BEGIN;

CREATE SCHEMA provider_payment;

CREATE TABLE provider_payment.outbox (
    id text PRIMARY KEY,
    operation text NOT NULL CHECK (operation IN ('authorize', 'void', 'capture', 'refund')),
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
    review_owner name,
    available_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX payment_due ON provider_payment.outbox (available_at, id)
    WHERE state = 'pending' AND review_owner IS NULL;
CREATE UNIQUE INDEX capture_intent ON provider_payment.outbox (session_id) WHERE operation = 'capture';
CREATE UNIQUE INDEX authorization_intent ON provider_payment.outbox (session_id) WHERE operation = 'authorize';
CREATE UNIQUE INDEX void_intent ON provider_payment.outbox (session_id) WHERE operation = 'void';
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
DECLARE
    intent_id text;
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
    ON CONFLICT (session_id) WHERE operation = 'authorize' DO NOTHING
    RETURNING id INTO intent_id;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.place_order_start(t, who, cart_id);
    PERFORM shop.place_order_record(t, cart_id, 'authorize', 'created', intent_id);
END
$$;

CREATE FUNCTION provider_payment.require_authorized(t text, who text, cart_id text, version numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        SELECT FROM public.cart_payment_collection link
        JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        JOIN public.payment_session s ON s.payment_collection_id = c.id AND s.deleted_at IS NULL
        WHERE link.cart_id = require_authorized.cart_id AND link.deleted_at IS NULL
          AND c.metadata @> jsonb_build_object('tenant', t, 'subject', who, 'cart_id', require_authorized.cart_id,
                                               'version', require_authorized.version)
          AND s.provider_id = 'pp_external' AND s.context->>'adapter_kind' = 'stripe'
          AND (s.status <> 'authorized' OR EXISTS (
              SELECT FROM provider_payment.outbox v WHERE v.session_id = s.id
                AND v.operation = 'void' AND v.state = 'pending'))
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
          AND NOT EXISTS (SELECT FROM provider_payment.outbox v
              WHERE v.operation = 'void' AND v.session_id = q.session_id AND v.state = 'succeeded')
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
          AND ((q.operation = 'authorize' AND s.status = 'pending_authorization')
            OR (q.operation = 'void' AND s.status = 'authorized' AND c.status = 'authorized'
                AND c.authorized_amount = q.amount AND coalesce(c.captured_amount, 0) = 0
                AND s.context->>'payment_reference' = q.payload->>'payment_reference'
                AND NOT EXISTS (SELECT FROM public."order" o WHERE o.id = held.id)
                AND NOT EXISTS (SELECT FROM public.order_payment_collection l WHERE l.payment_collection_id = c.id)
                AND NOT EXISTS (SELECT FROM public.payment p WHERE p.payment_session_id = s.id)))
          AND c.amount = q.amount AND s.amount = q.amount
          AND to_jsonb(q.amount * 100) = held.metadata#>'{quote,total}'
          AND s.currency_code = c.currency_code AND c.currency_code = held.currency_code
          AND c.currency_code = held.metadata#>>'{quote,currency}' AND c.currency_code = q.payload->>'currency'
    )
$$;

-- Operator only. Serialize with checkout and bind the request to one successful
-- pre-order authorization. Replaying the request returns its original intent.
CREATE FUNCTION provider_payment.request_void(t text, authorization_id text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    auth provider_payment.outbox;
    held public.cart;
    job provider_payment.outbox;
    prior text;
BEGIN
    SELECT * INTO auth FROM provider_payment.outbox q WHERE q.tenant = t AND q.id = authorization_id
        AND q.operation = 'authorize' AND q.adapter_kind = 'stripe' AND q.state = 'succeeded';
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO held FROM public.cart c WHERE c.id = auth.order_id
        AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = auth.actor FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT id INTO prior FROM provider_payment.outbox
        WHERE operation = 'void' AND session_id = auth.session_id;
    IF FOUND THEN RETURN prior; END IF;

    PERFORM FROM public.payment_collection WHERE id = auth.collection_id FOR UPDATE;
    INSERT INTO provider_payment.outbox
        (id, operation, tenant, actor, order_id, collection_id, session_id, amount, adapter_kind, payload)
    SELECT shop.uid('payvoid_'), 'void', t, auth.actor, held.id, auth.collection_id, auth.session_id,
        auth.amount, 'stripe', jsonb_build_object('operation', 'void', 'tenant', t, 'order_id', held.id,
            'session_id', auth.session_id, 'authorization_id', auth.id, 'currency', auth.payload->>'currency',
            'amount_minor', trim_scale(auth.amount * 100), 'payment_reference', s.context->>'payment_reference')
    FROM public.payment_session s WHERE s.id = auth.session_id
      AND s.context->>'payment_reference' COLLATE "C" ~ '^pi_[A-Za-z0-9]{1,125}$'
    FOR UPDATE OF s RETURNING * INTO job;
    IF NOT FOUND OR NOT provider_payment.authorization_is_current(job, held) THEN
        PERFORM shop.reject(409);
    END IF;
    PERFORM shop.place_order_record(t, held.id, 'void', 'created', job.id);
    RETURN job.id;
END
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
            -- A refund carries the key its caller replayed under, so the provider sees the same key the
            -- refund row does and one intent stays one intent on both sides. Only a refund that names a
            -- key adds the member, so every other intent keeps the payload it always sent.
            || coalesce((SELECT jsonb_build_object('idempotency_key', k.idempotency_key)
                FROM public.refund k WHERE k.id = intent_id AND k.idempotency_key IS NOT NULL), '{}'::jsonb)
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
    PERFORM shop.place_order_record(t, ord, op, 'created', intent_id);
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
        WHERE q.state = 'pending' AND q.review_owner IS NULL AND q.available_at <= statement_timestamp()
          AND kind IN ('generic', 'stripe') AND (q.adapter_kind IS NULL OR q.adapter_kind = kind)
        ORDER BY q.available_at, q.id
    LOOP
        IF candidate.operation IN ('authorize','void') THEN
            SELECT c.* INTO held FROM public.cart c WHERE c.id = candidate.order_id FOR UPDATE SKIP LOCKED;
            IF NOT FOUND AND EXISTS (SELECT FROM public.cart c WHERE c.id = candidate.order_id) THEN
                CONTINUE;
            END IF;
        END IF;

        SELECT q.* INTO job FROM provider_payment.outbox q
        WHERE q.id = candidate.id AND q.state = 'pending' AND q.review_owner IS NULL AND q.available_at <= statement_timestamp()
          AND (q.adapter_kind IS NULL OR q.adapter_kind = kind)
        FOR UPDATE SKIP LOCKED;
        IF NOT FOUND THEN CONTINUE; END IF;

        IF job.operation IN ('authorize','void') AND NOT provider_payment.authorization_is_current(job, held) THEN
            IF job.attempts = 0 THEN
                UPDATE provider_payment.outbox SET state = 'failed', lease = NULL, last_status = 409 WHERE id = job.id;
                PERFORM shop.place_order_record(job.tenant, job.order_id, job.operation, 'failed', job.id);
            ELSE
                -- An earlier request may have created a hold. Keep the intent
                -- pending for reconciliation without contacting the provider.
                UPDATE provider_payment.outbox SET lease = NULL, available_at = clock_timestamp() + interval '5 minutes'
                WHERE id = job.id;
                PERFORM shop.place_order_record(job.tenant, job.order_id, job.operation, 'unknown', job.id);
            END IF;
            CONTINUE;
        END IF;

        -- An expired lease can mean a worker stopped after the provider call.
        IF job.attempts > 0 THEN
            PERFORM shop.place_order_record(job.tenant, job.order_id, job.operation, 'unknown', job.id);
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

CREATE FUNCTION provider_payment.settle(intent_id text, lease_id uuid, status_code integer,
    payment_reference text, reviewer name) RETURNS boolean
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
    WHERE id = intent_id AND state = 'pending' AND lease = lease_id
      AND review_owner IS NOT DISTINCT FROM reviewer AND available_at > clock_timestamp();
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
        IF NOT FOUND THEN RETURN false; END IF;
        PERFORM shop.place_order_record(q.tenant, q.order_id, q.operation, 'unknown', q.id);
        RETURN true;
    END IF;

    -- Authorization starts before order placement. Follow the application's cart
    -- or order lock before locking the collection and session.
    IF q.operation IN ('authorize','void') THEN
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
        AND review_owner IS NOT DISTINCT FROM reviewer FOR UPDATE;
    IF NOT FOUND OR q.available_at <= clock_timestamp() THEN RETURN false; END IF;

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
    ELSIF q.operation = 'void' THEN
        IF NOT provider_payment.authorization_is_current(q, held) THEN
            RAISE EXCEPTION 'Void no longer matches a pre-order hold';
        END IF;
        IF confirmed THEN
            UPDATE public.payment_session SET status = 'canceled', updated_at = now() WHERE id = opened.id;
            UPDATE public.payment_collection SET status = 'canceled', authorized_amount = 0,
                raw_authorized_amount = shop.raw(0), updated_at = now() WHERE id = collected.id;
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
        lease = NULL, last_status = CASE WHEN reviewer IS NULL THEN status_code ELSE q.last_status END
    WHERE id = q.id;
    -- Confirmed captures and refunds already advanced inside shop.settle.
    IF q.operation IN ('authorize','void') OR declined THEN
        PERFORM shop.place_order_record(q.tenant, q.order_id, q.operation,
            CASE WHEN confirmed THEN 'confirmed' ELSE 'failed' END, q.id);
    END IF;
    RETURN true;
END
$$;

CREATE FUNCTION provider_payment.finish(intent_id text, lease_id uuid, status_code integer,
    payment_reference text DEFAULT NULL) RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT provider_payment.settle(intent_id, lease_id, status_code, payment_reference, NULL)
$$;

-- Only the database owner can delegate review access. The authenticated login
-- owns the claim even when it uses SET ROLE. Never expose the lease or payload.
CREATE VIEW provider_payment.reconciliation AS
SELECT tenant, id, operation, order_id, collection_id, session_id, amount,
    payload->>'currency' AS currency, adapter_kind, attempts, last_status,
    first_attempt_at, statement_timestamp() - first_attempt_at AS age,
    first_attempt_at + interval '5 minutes' AS deadline,
    first_attempt_at + interval '5 minutes' <= statement_timestamp() AS escalated,
    review_owner, CASE WHEN review_owner IS NOT NULL THEN available_at END AS claim_until,
    lease IS NULL OR available_at <= statement_timestamp() AS claimable
FROM provider_payment.outbox
WHERE state = 'pending' AND attempts > 0;

CREATE TABLE provider_payment.review_log (
    event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    intent_id text NOT NULL REFERENCES provider_payment.outbox(id),
    reviewer name NOT NULL DEFAULT session_user,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    decision text NOT NULL CHECK (decision IN ('claimed', 'confirmed', 'no_effect')),
    evidence_ref text,
    CHECK ((decision = 'claimed') = (evidence_ref IS NULL))
);

CREATE FUNCTION provider_payment.claim_review(t text, intent_id text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    job provider_payment.outbox;
BEGIN
    -- A lapsed review remains quarantined until another reviewer claims it.
    UPDATE provider_payment.outbox q
    SET review_owner = session_user, lease = gen_random_uuid(),
        available_at = clock_timestamp() + interval '15 minutes'
    WHERE q.tenant = t AND q.id = intent_id AND q.state = 'pending' AND q.attempts > 0
      AND (q.lease IS NULL OR q.available_at <= clock_timestamp())
    RETURNING q.* INTO job;
    IF NOT FOUND THEN RETURN NULL; END IF;
    PERFORM shop.place_order_record(t, job.order_id, job.operation, 'unknown', job.id);
    INSERT INTO provider_payment.review_log (intent_id, decision) VALUES (intent_id, 'claimed');
    RETURN job.lease;
END
$$;

CREATE FUNCTION provider_payment.resolve_review(t text, intent_id text, token uuid, outcome text,
    evidence text, payment_reference text DEFAULT NULL) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF outcome IS NULL OR outcome NOT IN ('confirmed', 'no_effect')
       OR evidence IS NULL OR evidence COLLATE "C" !~ '^[A-Za-z0-9][A-Za-z0-9_.:/-]{0,127}$'
       OR NOT EXISTS (SELECT FROM provider_payment.outbox q WHERE q.tenant = t AND q.id = intent_id
           AND q.review_owner = session_user AND q.lease = token) THEN
        RETURN false;
    END IF;
    -- Same lock order, eligibility checks and financial posting as delivery.
    IF NOT provider_payment.settle(intent_id, token,
        CASE WHEN outcome = 'confirmed' THEN 200 ELSE 422 END, payment_reference, session_user) THEN
        RETURN false;
    END IF;
    INSERT INTO provider_payment.review_log (intent_id, decision, evidence_ref)
    VALUES (intent_id, outcome, evidence);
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
