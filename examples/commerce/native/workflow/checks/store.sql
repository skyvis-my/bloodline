-- Roll back the fixture and every effect. This suite needs no provider credentials.
BEGIN;
DO $$
DECLARE
    rid text;
    run_id uuid;
    rev bigint;
    token uuid;
BEGIN
    IF has_schema_privilege('shop','place_order','USAGE')
       OR has_schema_privilege('shop_worker','place_order','USAGE')
       OR has_function_privilege('shop','place_order.advance(text,text,text,bigint,text,text,text)','EXECUTE')
       OR has_function_privilege('shop_worker','shop.place_order_record(text,text,text,text,text)','EXECUTE') THEN
        RAISE EXCEPTION 'Unexpected workflow access';
    END IF;
    rid := shop.cart_create('demo','alice','','{}') #>> '{cart,id}';
    BEGIN
        PERFORM shop.place_order_start('demo','bob',rid);
        RAISE EXCEPTION 'Started a workflow for another shopper';
    EXCEPTION WHEN SQLSTATE 'BC404' THEN NULL;
    END;
    run_id := place_order.start('demo','alice',rid);
    IF run_id IS DISTINCT FROM place_order.start('demo','alice',rid) THEN
        RAISE EXCEPTION 'Execution identity changed on replay';
    END IF;
    BEGIN
        PERFORM shop.place_order_record('demo',rid,'capture','confirmed','absent');
        RAISE EXCEPTION 'Accepted a capture without a settlement';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    rev := place_order.record('demo',rid,'authorize','created','hold');
    BEGIN
        PERFORM place_order.advance('demo','alice',rid,rev - 1,'authorize','confirmed','hold');
        RAISE EXCEPTION 'Accepted stale provider result';
    EXCEPTION WHEN serialization_failure THEN NULL;
    END;
    rev := place_order.record('demo',rid,'authorize','unknown','hold');
    IF rev <> 2 OR place_order.record('demo',rid,'authorize','unknown','hold') <> rev THEN
        RAISE EXCEPTION 'Duplicate delivery advanced revision';
    END IF;
    rev := place_order.record('demo',rid,'authorize','failed','other');
    IF NOT EXISTS (SELECT FROM place_order.execution WHERE id = run_id AND state = 'unknown') THEN
        RAISE EXCEPTION 'Unrelated result cleared an unknown provider effect';
    END IF;
    BEGIN
        PERFORM place_order.claim('demo','alice',rid,rev);
        RAISE EXCEPTION 'Claimed ambiguous payment';
    EXCEPTION WHEN serialization_failure THEN NULL;
    END;
    rev := place_order.record('demo',rid,'authorize','failed','hold');
    BEGIN
        PERFORM place_order.record('demo',rid,'authorize','confirmed','hold');
        RAISE EXCEPTION 'Contradictory authorization result accepted';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    token := place_order.claim('demo','alice',rid,rev);
    BEGIN
        PERFORM place_order.claim('demo','alice',rid,rev);
        RAISE EXCEPTION 'Claim replaced an active lease';
    EXCEPTION WHEN serialization_failure THEN NULL;
    END;
    UPDATE place_order.execution SET lease_until = clock_timestamp() - interval '1 second' WHERE id = run_id;
    IF place_order.claim('demo','alice',rid,rev) IS NOT DISTINCT FROM token THEN
        RAISE EXCEPTION 'Reclaim reused the expired lease';
    END IF;
    BEGIN
        PERFORM place_order.advance('demo','alice',rid,rev,'compensation','created',token::text);
        RAISE EXCEPTION 'Expired owner advanced under a replacement lease';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    BEGIN
        DELETE FROM place_order.transition WHERE execution_id = run_id;
        RAISE EXCEPTION 'History deletion accepted' USING ERRCODE = 'XX000';
    EXCEPTION WHEN raise_exception THEN NULL;
    END;
    IF (SELECT count(*) FROM place_order.transition WHERE execution_id = run_id) <> 4 THEN
        RAISE EXCEPTION 'Unexpected history length';
    END IF;
END
$$;
ROLLBACK;
