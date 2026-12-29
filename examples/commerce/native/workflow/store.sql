BEGIN;

CREATE SCHEMA place_order;
REVOKE ALL ON SCHEMA place_order FROM PUBLIC;

-- One execution follows a cart through checkout, including pre-order authorization.
-- Keep the definition version separate from the optimistic concurrency revision.
CREATE TABLE place_order.execution (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    definition_version integer NOT NULL DEFAULT 1 CHECK (definition_version = 1),
    tenant text NOT NULL CHECK (tenant <> ''),
    actor text NOT NULL CHECK (actor <> ''),
    cart_id text NOT NULL CHECK (cart_id <> ''),
    revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
    state text NOT NULL DEFAULT 'running' CHECK (state IN
        ('running','waiting','unknown','failed','compensating','compensated','completed')),
    lease uuid,
    lease_until timestamptz,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (tenant, cart_id),
    CHECK ((lease IS NULL) = (lease_until IS NULL))
);

CREATE TABLE place_order.transition (
    execution_id uuid NOT NULL REFERENCES place_order.execution,
    revision bigint NOT NULL CHECK (revision > 0),
    step text NOT NULL CHECK (step IN ('authorize','void','stock','order','capture','settlement',
        'fulfillment','cancellation','refund','compensation')),
    outcome text NOT NULL CHECK (outcome IN ('created','unknown','confirmed','failed')),
    effect_id text NOT NULL CHECK (octet_length(effect_id) BETWEEN 1 AND 512),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (execution_id, revision),
    UNIQUE (execution_id, step, effect_id, outcome)
);
CREATE UNIQUE INDEX one_effect_result ON place_order.transition (execution_id, step, effect_id)
    WHERE outcome IN ('confirmed','failed');

CREATE FUNCTION place_order.immutable() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    RAISE EXCEPTION 'PlaceOrder history is append-only';
END
$$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON place_order.transition
    FOR EACH STATEMENT EXECUTE FUNCTION place_order.immutable();

CREATE FUNCTION place_order.start(t text, who text, cart_id text) RETURNS uuid
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    execution_id uuid;
BEGIN
    PERFORM FROM public.cart c WHERE c.id = start.cart_id AND shop.cart_access(c, t, who);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    INSERT INTO place_order.execution (tenant, actor, cart_id)
    VALUES (t, who, start.cart_id) ON CONFLICT DO NOTHING;
    SELECT e.id INTO STRICT execution_id FROM place_order.execution e
        WHERE e.tenant = t AND e.actor = who AND e.cart_id = start.cart_id;
    RETURN execution_id;
END
$$;

-- A claim is exclusive at the current revision. Reclaiming an expired lease
-- replaces the token even when the worker died before committing a transition.
CREATE FUNCTION place_order.claim(t text, who text, cart_id text, expected bigint) RETURNS uuid SECURITY DEFINER
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    token uuid;
BEGIN
    UPDATE place_order.execution e SET lease = gen_random_uuid(),
        lease_until = clock_timestamp() + interval '60 seconds'
    WHERE e.tenant = t AND e.actor = who AND e.cart_id = claim.cart_id
      AND e.revision = expected AND e.state = 'failed'
      AND (e.lease IS NULL OR e.lease_until <= clock_timestamp())
    RETURNING e.lease INTO token;
    IF NOT FOUND THEN RAISE EXCEPTION 'PlaceOrder unavailable' USING ERRCODE = '40001'; END IF;
    RETURN token;
END
$$;

CREATE FUNCTION place_order.advance(t text, who text, cart_id text, expected bigint,
    step text, outcome text, effect_id text) RETURNS bigint
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    run place_order.execution;
    next_state text;
    unresolved text;
    undo_started boolean;
BEGIN
    SELECT e.* INTO run FROM place_order.execution e
    WHERE e.tenant = t AND e.actor = who AND e.cart_id = advance.cart_id FOR UPDATE;
    IF NOT FOUND OR run.revision IS DISTINCT FROM expected THEN
        RAISE EXCEPTION 'Stale PlaceOrder revision' USING ERRCODE = '40001';
    END IF;
    IF EXISTS (SELECT FROM place_order.transition x WHERE x.execution_id = run.id
        AND x.step = advance.step AND x.effect_id = advance.effect_id AND x.outcome = advance.outcome) THEN
        RETURN run.revision;
    END IF;
    SELECT EXISTS (SELECT FROM place_order.transition x WHERE x.execution_id = run.id
        AND x.step = 'compensation' AND x.outcome = 'created') INTO undo_started;
    IF run.state = 'compensated' OR (step = 'fulfillment' AND undo_started)
       OR (step IN ('compensation','cancellation') AND run.state IN ('unknown','waiting'))
       OR (step = 'compensation' AND outcome = 'created' AND
           (run.state <> 'failed' OR run.lease IS NULL OR run.lease_until <= clock_timestamp()
            OR effect_id IS DISTINCT FROM run.lease::text))
       OR (step = 'compensation' AND outcome <> 'created' AND run.state <> 'compensating')
       OR EXISTS (SELECT FROM place_order.transition x WHERE x.execution_id = run.id
          AND x.step = advance.step AND x.effect_id = advance.effect_id AND x.outcome IN ('confirmed','failed')) THEN
        PERFORM shop.reject(409);
    END IF;

    INSERT INTO place_order.transition (execution_id, revision, step, outcome, effect_id)
        VALUES (run.id, run.revision + 1, advance.step, advance.outcome, advance.effect_id);

    -- A separate event (including settlement) cannot erase an unresolved
    -- provider result. Only a terminal result for that specific effect clears it.
    SELECT x.outcome INTO unresolved FROM place_order.transition x
    WHERE x.execution_id = run.id AND (x.outcome = 'unknown' OR
        (x.outcome = 'created' AND x.step IN ('authorize','void','capture','refund'))) AND NOT EXISTS (
        SELECT FROM place_order.transition result WHERE result.execution_id = run.id
          AND result.step = x.step AND result.effect_id = x.effect_id
          AND result.outcome IN ('confirmed','failed'))
    ORDER BY (x.outcome = 'unknown') DESC LIMIT 1;

    next_state := CASE
        WHEN unresolved = 'unknown' THEN 'unknown'
        WHEN unresolved = 'created' THEN 'waiting'
        WHEN step = 'compensation' AND outcome = 'created' THEN 'compensating'
        WHEN step IN ('compensation','cancellation') AND outcome = 'confirmed' THEN 'compensated'
        WHEN undo_started THEN 'failed'
        WHEN step = 'settlement' THEN run.state
        WHEN step = 'fulfillment' AND outcome = 'confirmed' THEN 'completed'
        WHEN outcome = 'failed' THEN 'failed'
        WHEN run.state = 'completed' OR EXISTS (SELECT FROM place_order.transition x
            WHERE x.execution_id = run.id AND x.step = 'fulfillment' AND x.outcome = 'confirmed') THEN 'completed'
        ELSE 'running' END;
    UPDATE place_order.execution e SET state = next_state, revision = run.revision + 1,
        updated_at = clock_timestamp(),
        lease = CASE WHEN next_state = 'compensating' THEN run.lease END,
        lease_until = CASE WHEN next_state = 'compensating' THEN run.lease_until END
    WHERE e.id = run.id;
    RETURN run.revision + 1;
END
$$;

CREATE FUNCTION place_order.record(t text, cart_id text, step text, outcome text, effect_id text)
RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    run place_order.execution;
BEGIN
    SELECT e.* INTO run FROM place_order.execution e
        WHERE e.tenant = t AND e.cart_id = record.cart_id FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    -- Local undo invokes normal domain routines. The compensator owns their
    -- transitions and records any deferred provider refund explicitly.
    IF run.state = 'compensating' AND step <> 'fulfillment' THEN RETURN run.revision; END IF;
    RETURN place_order.advance(t, run.actor, record.cart_id, run.revision, step, outcome, effect_id);
END
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA place_order FROM PUBLIC;

CREATE OR REPLACE FUNCTION shop.place_order_start(t text, who text, cart_id text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM place_order.start(t, who, cart_id);
END
$$;

-- Only domain facts committed in this transaction or already durable may
-- enter through the application role. Never accept arbitrary workflow state.
CREATE OR REPLACE FUNCTION shop.place_order_record(t text, cart_id text, step text, outcome text,
    effect_id text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM place_order.execution e
        WHERE e.tenant = t AND e.cart_id = place_order_record.cart_id) THEN RETURN; END IF;
    IF NOT (CASE
        WHEN step IN ('stock','order','cancellation') AND outcome = 'confirmed' AND effect_id = cart_id THEN
            EXISTS (SELECT FROM public."order" o WHERE o.id = cart_id AND o.metadata->>'tenant' = t
                AND o.deleted_at IS NULL AND CASE WHEN step = 'cancellation' THEN o.canceled_at IS NOT NULL
                    ELSE o.metadata ? 'checkout_inventory' END)
        WHEN step = 'fulfillment' AND outcome IN ('created','confirmed') THEN
            EXISTS (SELECT FROM public.fulfillment f JOIN public.order_fulfillment l ON l.fulfillment_id = f.id
                JOIN public."order" o ON o.id = l.order_id AND o.metadata->>'tenant' = t
                WHERE l.order_id = cart_id AND f.id = effect_id AND l.deleted_at IS NULL
                  AND f.deleted_at IS NULL AND f.canceled_at IS NULL AND f.shipped_at IS NOT NULL
                  AND (outcome = 'created' OR (f.delivered_at IS NOT NULL AND o.status = 'completed')))
        WHEN step IN ('capture','refund','settlement') AND outcome = 'confirmed' THEN
            EXISTS (SELECT FROM public.order_transaction tx JOIN public."order" o ON o.id = tx.order_id
                WHERE tx.order_id = cart_id AND tx.deleted_at IS NULL AND o.metadata->>'tenant' = t
                AND CASE WHEN step = 'settlement' THEN tx.id = effect_id
                    ELSE tx.reference = step AND tx.reference_id = effect_id END)
        WHEN step IN ('authorize','void','capture','refund') THEN
            EXISTS (SELECT FROM provider_payment.outbox q WHERE q.tenant = t AND q.order_id = cart_id
                AND q.operation = step AND q.id = effect_id AND CASE outcome
                    WHEN 'created' THEN q.state = 'pending'
                    WHEN 'unknown' THEN q.state = 'pending' AND q.attempts > 0
                    WHEN 'confirmed' THEN q.state = 'succeeded'
                    WHEN 'failed' THEN q.state = 'failed' ELSE false END)
        ELSE false END) THEN
        PERFORM shop.reject(409);
    END IF;
    PERFORM place_order.record(t, cart_id, step, outcome, effect_id);
END
$$;

-- The order lock held by dispatch and recovery serializes this decision with
-- compensation. Item-level dispatch can precede the first shipment event.
CREATE FUNCTION shop.place_order_require_dispatch(t text, cart_id text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM place_order.execution e JOIN place_order.transition x ON x.execution_id = e.id
        WHERE e.tenant = t AND e.cart_id = place_order_require_dispatch.cart_id
          AND x.step = 'compensation' AND x.outcome = 'created') THEN
        PERFORM shop.reject(409);
    END IF;
END
$$;

REVOKE EXECUTE ON FUNCTION shop.place_order_require_dispatch(text,text), shop.place_order_start(text,text,text),
    shop.place_order_record(text,text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shop.place_order_require_dispatch(text,text), shop.place_order_start(text,text,text),
    shop.place_order_record(text,text,text,text,text) TO shop;
COMMIT;
