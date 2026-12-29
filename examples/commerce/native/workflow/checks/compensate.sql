-- Run against the native seed before installing fault injection.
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
        SELECT revision INTO STRICT rev FROM place_order.execution WHERE cart_id = rid;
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
        END IF;
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev - 1,token);
            RAISE EXCEPTION 'Old revision accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        UPDATE place_order.execution SET lease_until = clock_timestamp() - interval '1 second' WHERE cart_id = rid;
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev,token);
            RAISE EXCEPTION 'Expired lease accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        token := place_order.claim('demo','alice',rid,rev);
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev,gen_random_uuid());
            RAISE EXCEPTION 'Wrong owner accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF place_order.finish_recovery('demo','alice',rid,rev,token) IS DISTINCT FROM
            (CASE WHEN scenario = 'external' THEN 'waiting' ELSE 'compensated' END) THEN
            RAISE EXCEPTION 'Wrong recovery outcome for %',scenario;
        END IF;
        SELECT revision INTO STRICT rev FROM place_order.execution WHERE cart_id = rid;
        IF scenario = 'external' THEN
            BEGIN
                PERFORM shop.fulfilladmin_create('demo','admin',rid,dispatch);
                RAISE EXCEPTION 'Partial dispatch allowed during compensation';
            EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
            END;
            BEGIN
                PERFORM shop.fulfill('demo','admin',rid,'{"status":"shipped"}');
                RAISE EXCEPTION 'Order shipped during compensation';
            EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
            END;
            IF NOT EXISTS (SELECT FROM public."order" WHERE id = rid AND canceled_at IS NULL)
               OR (SELECT stocked_quantity FROM public.inventory_level WHERE id = 'ilevel_tea') <> original - 2 THEN
                RAISE EXCEPTION 'Released before refund confirmation';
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
            UPDATE provider_payment.outbox SET available_at = statement_timestamp() WHERE id = job.intent_id;
            SELECT * INTO STRICT job FROM provider_payment.take('generic');
            IF NOT provider_payment.finish(job.intent_id,job.lease_id::uuid,200) THEN
                RAISE EXCEPTION 'Refund did not settle';
            END IF;
            SELECT revision INTO STRICT rev FROM place_order.execution WHERE cart_id = rid;
            token := place_order.claim('demo','alice',rid,rev);
            rev := place_order.compensate('demo','alice',rid,rev,token);
        END IF;
        BEGIN
            PERFORM place_order.compensate('demo','alice',rid,rev,token);
            RAISE EXCEPTION 'Duplicate compensation accepted';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF NOT EXISTS (SELECT FROM place_order.execution WHERE cart_id = rid AND state = 'compensated' AND revision = rev)
           OR NOT EXISTS (SELECT FROM public."order" WHERE id = rid AND status = 'canceled' AND canceled_at IS NOT NULL)
           OR (SELECT stocked_quantity FROM public.inventory_level WHERE id = 'ilevel_tea') IS DISTINCT FROM original
           OR (SELECT count(*) FROM public.notification WHERE resource_id = rid AND trigger_type = 'order.cancelled') <> 1
           OR (SELECT count(*) FROM public.order_transaction WHERE order_id = rid) <>
                (CASE WHEN scenario = 'declined' THEN 0 ELSE 2 END)
           OR (SELECT coalesce(sum(amount),0) FROM public.order_transaction WHERE order_id = rid) <> 0 THEN
            RAISE EXCEPTION 'Incomplete or duplicated compensation for %',scenario;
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
