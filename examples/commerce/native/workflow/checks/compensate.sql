-- Run against the native seed before installing fault injection. Every rejected
-- attempt must leave the history and the domain rows untouched, and the surviving
-- timeline must name one durable effect per step.
\set ON_ERROR_STOP on
BEGIN;
ALTER SEQUENCE shop.event_seq RESTART;

DO $$
DECLARE
    scenario text;
    rid text;
    col text;
    sess text;
    version jsonb;
    original numeric;
    rev bigint;
    token uuid;
    undo uuid;
    run_id uuid;
    history bigint;
    timeline text;
    expected text[];
    job record;
    dispatch constant jsonb := '{"location_id":"loc_demo","provider_id":"manual_manual","items":[{"id":"tea","quantity":1}]}';
BEGIN
    IF has_function_privilege('shop', 'place_order.compensate(text,text,text,bigint,uuid)', 'EXECUTE')
       OR has_function_privilege('shop_worker', 'place_order.compensate(text,text,text,bigint,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'Unexpected compensation access';
    END IF;
    SELECT stocked_quantity INTO STRICT original FROM public.inventory_level WHERE id = 'ilevel_tea';
    PERFORM provider_payment.enable();
    FOREACH scenario IN ARRAY ARRAY['offline','declined','external'] LOOP
        rid := shop.cart_create('demo','alice','','{}') #>> '{cart,id}';
        PERFORM shop.add_line('demo','alice',rid,'{"product_id":"tea","quantity":2}');
        version := shop.quote('demo','alice',rid,
            '{"email":"alice@example.test","country":"us","address":"1 Main St","coupon":""}') #> '{cart,version}';
        col := shop.collection('demo','alice','',jsonb_build_object('cart_id',rid)) #>> '{payment_collection,id}';
        sess := shop.session('demo','alice',col, CASE WHEN scenario = 'offline'
            THEN '{"provider_id":"offline","offline":true}'::jsonb
            ELSE '{"provider_id":"external","data":{"payment_reference":"pi_Compensate"}}'::jsonb END)
            #>> '{payment_session,id}';
        PERFORM shop.checkout('demo','alice',rid,jsonb_build_object('version',version));
        PERFORM shop.capture('demo','admin',sess,'{}');
        IF scenario <> 'offline' THEN
            UPDATE provider_payment.outbox SET available_at = statement_timestamp() WHERE order_id = rid;
            SELECT * INTO STRICT job FROM provider_payment.take('generic');
            IF NOT provider_payment.finish(job.intent_id,job.lease_id::uuid,
                                          CASE WHEN scenario = 'declined' THEN 422 ELSE 200 END) THEN
                RAISE EXCEPTION 'Could not settle capture';
            END IF;
        END IF;
        SELECT id, revision INTO STRICT run_id, rev FROM place_order.execution WHERE cart_id = rid;
        IF scenario <> 'declined' THEN
            rev := place_order.advance('demo','alice',rid,rev,'fulfillment','unknown',rid);
            BEGIN
                PERFORM place_order.claim('demo','alice',rid,rev);
                RAISE EXCEPTION 'Unresolved fulfillment allowed compensation';
            EXCEPTION WHEN serialization_failure THEN NULL;
            END;
            rev := place_order.advance('demo','alice',rid,rev,'fulfillment','failed',rid);
        END IF;
        token := place_order.claim('demo','alice',rid,rev);
        history := (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id);
        IF scenario = 'external' THEN
            -- Creating a dispatch first must prevent even queuing the refund.
            BEGIN
                PERFORM shop.fulfilladmin_create('demo','admin',rid,dispatch);
                BEGIN
                    PERFORM place_order.compensate('demo','alice',rid,rev,token);
                    RAISE EXCEPTION 'Active dispatch allowed refund';
                EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
                END;
                RAISE SQLSTATE 'PT001';
            EXCEPTION WHEN SQLSTATE 'PT001' THEN NULL;
            END;
            IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history
               OR (SELECT lease FROM place_order.execution WHERE id = run_id) IS DISTINCT FROM token
               OR EXISTS (SELECT FROM public.order_fulfillment l JOIN public.fulfillment f ON f.id = l.fulfillment_id
                          WHERE l.order_id = rid AND l.deleted_at IS NULL AND f.deleted_at IS NULL) THEN
                RAISE EXCEPTION 'Refused refund kept history, a claim or an open dispatch';
            END IF;
        END IF;
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev - 1,token);
            RAISE EXCEPTION 'Old revision accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history
           OR (SELECT lease FROM place_order.execution WHERE id = run_id) IS DISTINCT FROM token THEN
            RAISE EXCEPTION 'Stale revision attempt changed the timeline or the owner';
        END IF;
        UPDATE place_order.execution SET lease_until = clock_timestamp() - interval '1 second' WHERE cart_id = rid;
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev,token);
            RAISE EXCEPTION 'Expired lease accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history
           OR (SELECT lease_until > clock_timestamp() FROM place_order.execution WHERE id = run_id) IS NOT FALSE THEN
            RAISE EXCEPTION 'Rejected compensation renewed an expired lease';
        END IF;
        token := place_order.claim('demo','alice',rid,rev);
        undo := token;
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev,gen_random_uuid());
            RAISE EXCEPTION 'Wrong owner accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history
           OR (SELECT lease FROM place_order.execution WHERE id = run_id) IS DISTINCT FROM token THEN
            RAISE EXCEPTION 'Foreign owner took the claim or wrote history';
        END IF;
        IF place_order.finish_recovery('demo','alice',rid,rev,token) IS DISTINCT FROM
            (CASE WHEN scenario = 'external' THEN 'waiting' ELSE 'compensated' END) THEN
            RAISE EXCEPTION 'Wrong recovery outcome for %',scenario;
        END IF;
        SELECT revision INTO STRICT rev FROM place_order.execution WHERE cart_id = rid;
        IF scenario = 'external' THEN
            IF place_order.recovery_state('demo','alice',rid,rev) <> 'unknown' THEN
                RAISE EXCEPTION 'Deferred refund read as ready to cancel';
            END IF;
            history := (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id);
            BEGIN
                PERFORM shop.fulfilladmin_create('demo','admin',rid,dispatch);
                RAISE EXCEPTION 'Partial dispatch allowed during compensation';
            EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
            END;
            BEGIN
                PERFORM shop.place_order_require_dispatch('demo',rid);
                RAISE EXCEPTION 'Compensation left item dispatch open';
            EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
            END;
            IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history THEN
                RAISE EXCEPTION 'Blocked dispatch changed the compensation timeline';
            END IF;
            BEGIN
                PERFORM shop.fulfill('demo','admin',rid,'{"status":"shipped"}');
                RAISE EXCEPTION 'Order shipped during compensation';
            EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
            END;
            IF NOT EXISTS (SELECT FROM public."order" WHERE id = rid AND canceled_at IS NULL)
               OR (SELECT stocked_quantity FROM public.inventory_level WHERE id = 'ilevel_tea') <> original - 2 THEN
                RAISE EXCEPTION 'Released before refund confirmation';
            END IF;
            IF (SELECT count(*) FROM public.order_transaction WHERE order_id = rid AND reference = 'refund'
                    AND deleted_at IS NULL) <> 0
               OR (SELECT state FROM place_order.execution WHERE id = run_id) <> 'waiting'
               OR EXISTS (SELECT FROM place_order.execution WHERE id = run_id AND lease IS NOT NULL) THEN
                RAISE EXCEPTION 'Queued refund settled locally or kept an open claim';
            END IF;
            UPDATE provider_payment.outbox SET available_at = statement_timestamp() WHERE order_id = rid AND state = 'pending';
            SELECT * INTO STRICT job FROM provider_payment.take('generic');
            IF job.operation <> 'refund' OR NOT provider_payment.finish(job.intent_id,job.lease_id::uuid,0) THEN
                RAISE EXCEPTION 'Missing refund attempt';
            END IF;
            SELECT revision INTO STRICT rev FROM place_order.execution WHERE cart_id = rid;
            BEGIN
                PERFORM place_order.claim('demo','alice',rid,rev);
                RAISE EXCEPTION 'Unresolved refund allowed compensation';
            EXCEPTION WHEN serialization_failure THEN NULL;
            END;
            IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history + 1
               OR (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id AND step = 'refund'
                       AND effect_id = job.intent_id AND outcome IN ('confirmed','failed')) <> 0
               OR NOT EXISTS (SELECT FROM place_order.transition WHERE execution_id = run_id AND step = 'refund'
                              AND outcome = 'unknown' AND effect_id = job.intent_id) THEN
                RAISE EXCEPTION 'Uncertain refund is not one unresolved effect';
            END IF;
            UPDATE provider_payment.outbox SET available_at = statement_timestamp() WHERE id = job.intent_id;
            SELECT * INTO STRICT job FROM provider_payment.take('generic');
            IF NOT provider_payment.finish(job.intent_id,job.lease_id::uuid,200) THEN
                RAISE EXCEPTION 'Refund did not settle';
            END IF;
            SELECT revision INTO STRICT rev FROM place_order.execution WHERE cart_id = rid;
            IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history + 3
               OR (SELECT count(*) FROM provider_payment.outbox WHERE tenant = 'demo' AND order_id = rid
                       AND operation = 'refund') <> 1
               OR (SELECT count(*) FROM place_order.transition x WHERE x.execution_id = run_id AND x.step = 'refund'
                       AND x.effect_id = job.intent_id AND x.outcome = 'confirmed') <> 1
               OR NOT EXISTS (SELECT FROM place_order.transition x
                        JOIN public.order_transaction t ON t.id = x.effect_id AND t.reference = 'refund'
                            AND t.order_id = rid AND t.deleted_at IS NULL
                        WHERE x.execution_id = run_id AND x.step = 'settlement' AND x.outcome = 'confirmed'
                          AND x.revision = rev)
               OR place_order.recovery_state('demo','alice',rid,rev) <> 'failed' THEN
                RAISE EXCEPTION 'Settled refund is not one confirmed effect with one settlement';
            END IF;
            token := place_order.claim('demo','alice',rid,rev);
            rev := place_order.compensate('demo','alice',rid,rev,token);
        END IF;
        history := (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id);
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev,token);
            RAISE EXCEPTION 'Duplicate compensation accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> history
           OR (SELECT count(*) FROM public.order_transaction WHERE order_id = rid AND reference = 'refund'
                   AND deleted_at IS NULL) <> (CASE WHEN scenario = 'declined' THEN 0 ELSE 1 END)
           OR EXISTS (SELECT FROM place_order.execution WHERE id = run_id AND lease IS NOT NULL) THEN
            RAISE EXCEPTION 'Rejected replay changed history, money or kept the claim open for %',scenario;
        END IF;
        IF NOT EXISTS (SELECT FROM place_order.execution WHERE cart_id = rid AND state = 'compensated' AND revision = rev)
           OR NOT EXISTS (SELECT FROM public."order" WHERE id = rid AND status = 'canceled' AND canceled_at IS NOT NULL)
           OR (SELECT stocked_quantity FROM public.inventory_level WHERE id = 'ilevel_tea') IS DISTINCT FROM original
           OR (SELECT count(*) FROM public.notification WHERE resource_id = rid AND trigger_type = 'order.cancelled') <> 1
           OR (SELECT count(*) FROM public.order_transaction WHERE order_id = rid) <>
                (CASE WHEN scenario = 'declined' THEN 0 ELSE 2 END)
           OR (SELECT coalesce(sum(amount),0) FROM public.order_transaction WHERE order_id = rid) <> 0 THEN
            RAISE EXCEPTION 'Incomplete or duplicated compensation for %',scenario;
        END IF;
        -- The surviving history is the evidence: one dense row per revision, one final
        -- result per effect, and each terminal effect naming one durable domain record.
        timeline := (SELECT string_agg(x.step || '/' || x.outcome,' ' ORDER BY x.revision)
                     FROM place_order.transition x WHERE x.execution_id = run_id);
        expected := ARRAY['stock/confirmed','order/confirmed'] || CASE scenario
            WHEN 'offline' THEN ARRAY['capture/confirmed','settlement/confirmed']
            WHEN 'declined' THEN ARRAY['capture/created','capture/failed']
            ELSE ARRAY['capture/created','capture/confirmed','settlement/confirmed'] END
          || CASE WHEN scenario = 'declined' THEN ARRAY[]::text[]
                  ELSE ARRAY['fulfillment/unknown','fulfillment/failed'] END
          || CASE WHEN scenario = 'external' THEN ARRAY['compensation/created','refund/created','refund/unknown',
                      'refund/confirmed','settlement/confirmed','compensation/created','compensation/confirmed']
                  ELSE ARRAY['compensation/created','compensation/confirmed'] END;
        IF timeline <> array_to_string(expected,' ') THEN
            RAISE EXCEPTION 'Timeline % for % instead of %',timeline,scenario,array_to_string(expected,' ');
        END IF;
        IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> cardinality(expected)
           OR (SELECT count(DISTINCT revision) FROM place_order.transition WHERE execution_id = run_id)
                <> cardinality(expected)
           OR (SELECT max(revision) FROM place_order.transition WHERE execution_id = run_id) <> cardinality(expected)
           OR (SELECT revision FROM place_order.execution WHERE id = run_id) <> cardinality(expected)
           OR EXISTS (SELECT FROM (SELECT revision, recorded_at < lag(recorded_at) OVER (ORDER BY revision) AS behind
                                   FROM place_order.transition WHERE execution_id = run_id) h WHERE h.behind) THEN
            RAISE EXCEPTION 'History and revision counter disagree for %',scenario;
        END IF;
        IF EXISTS (SELECT FROM place_order.transition x WHERE x.execution_id = run_id
                   AND ((x.step IN ('stock','order') AND x.effect_id <> rid)
                     OR (x.step = 'compensation' AND x.effect_id NOT IN (undo::text,token::text))))
           OR EXISTS (SELECT FROM place_order.transition WHERE execution_id = run_id
                      GROUP BY step, effect_id
                      HAVING count(*) FILTER (WHERE outcome IN ('confirmed','failed')) > 1)
           OR (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id
                   AND step = 'compensation' AND outcome = 'created') <> (CASE WHEN scenario = 'external' THEN 2 ELSE 1 END)
           OR NOT EXISTS (SELECT FROM place_order.transition WHERE execution_id = run_id
                   AND step = 'compensation' AND outcome = 'confirmed' AND effect_id = token::text)
           OR scenario = 'external' AND EXISTS (SELECT FROM place_order.transition WHERE execution_id = run_id
                   AND step = 'compensation' AND outcome = 'confirmed' AND effect_id = undo::text) THEN
            RAISE EXCEPTION 'Compensation effects are not the claims that opened them for %',scenario;
        END IF;
        IF EXISTS (SELECT FROM place_order.transition x WHERE x.execution_id = run_id
                   AND x.step IN ('capture','refund','settlement') AND x.outcome = 'confirmed'
                   AND (SELECT count(*) FROM public.order_transaction t
                        WHERE t.order_id = rid AND t.deleted_at IS NULL
                          AND (CASE WHEN x.step = 'settlement' THEN t.id = x.effect_id
                                    ELSE t.reference = x.step AND t.reference_id = x.effect_id END)) <> 1)
           OR (SELECT count(*) FROM public.order_transaction WHERE order_id = rid AND reference = 'capture'
                   AND deleted_at IS NULL) <> (CASE WHEN scenario = 'declined' THEN 0 ELSE 1 END)
           OR (SELECT count(*) FROM public.order_transaction WHERE order_id = rid AND reference = 'refund'
                   AND deleted_at IS NULL) <> (CASE WHEN scenario = 'declined' THEN 0 ELSE 1 END)
           OR (SELECT count(*) FROM provider_payment.outbox WHERE tenant = 'demo' AND order_id = rid
                   AND operation = 'capture') <> (CASE WHEN scenario = 'offline' THEN 0 ELSE 1 END)
           OR (SELECT count(*) FROM provider_payment.outbox WHERE tenant = 'demo' AND order_id = rid
                   AND operation = 'refund') <> (CASE WHEN scenario = 'external' THEN 1 ELSE 0 END)
           OR scenario <> 'offline' AND NOT EXISTS (SELECT FROM place_order.transition x
                    JOIN provider_payment.outbox q ON q.id = x.effect_id
                    WHERE x.execution_id = run_id AND x.step = 'capture' AND x.outcome IN ('confirmed','failed')
                      AND q.tenant = 'demo' AND q.order_id = rid AND q.operation = 'capture'
                      AND q.payload->>'payment_reference' = 'pi_Compensate'
                      AND q.state = CASE x.outcome WHEN 'confirmed' THEN 'succeeded' ELSE 'failed' END)
           OR scenario = 'external' AND NOT EXISTS (SELECT FROM provider_payment.outbox charged,
                        provider_payment.outbox returned
                        WHERE charged.tenant = 'demo' AND charged.order_id = rid AND charged.operation = 'capture'
                          AND charged.state = 'succeeded' AND returned.tenant = 'demo'
                          AND returned.order_id = rid AND returned.operation = 'refund'
                          AND returned.state = 'succeeded' AND returned.amount = charged.amount
                          AND returned.payload->>'payment_reference' = charged.payload->>'payment_reference') THEN
            RAISE EXCEPTION 'Money evidence for % is not one durable record per effect',scenario;
        END IF;
        IF EXISTS (SELECT FROM place_order.transition x WHERE x.execution_id = run_id
                   AND (x.outcome = 'unknown' OR (x.outcome = 'created'
                        AND x.step IN ('authorize','void','capture','refund')))
                   AND NOT EXISTS (SELECT FROM place_order.transition y WHERE y.execution_id = x.execution_id
                        AND y.step = x.step AND y.effect_id = x.effect_id
                        AND y.outcome IN ('confirmed','failed')))
           OR EXISTS (SELECT FROM public.order_fulfillment l JOIN public.fulfillment f ON f.id = l.fulfillment_id
                      WHERE l.order_id = rid AND l.deleted_at IS NULL AND f.deleted_at IS NULL
                        AND f.canceled_at IS NULL)
           OR (SELECT count(*) FROM public.notification WHERE resource_id = rid) <> 2
           OR (SELECT count(DISTINCT trigger_type) FROM public.notification WHERE resource_id = rid) <> 2 THEN
            RAISE EXCEPTION 'Compensation for % closed over an open effect, dispatch or message',scenario;
        END IF;
        IF to_regclass('ledger.commerce_discrepancies') IS NOT NULL THEN
            IF EXISTS (SELECT FROM ledger.commerce_discrepancies) THEN
                RAISE EXCEPTION 'Compensation ledger mismatch for %',scenario;
            END IF;
        END IF;
    END LOOP;
END;
$$;
ROLLBACK;
