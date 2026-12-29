-- Run before interruption and again after HTTP replay. Check the timeline
-- independently of the snapshot comparison so two empty histories cannot pass.
BEGIN READ ONLY;
DO $$
DECLARE
    placed text;
    run place_order.execution;
    captured text;
    refunded text;
    history text[];
BEGIN
    SELECT resource INTO STRICT placed FROM critical.commands
    WHERE (tenant, subject, operation, request_key, expected) = ('demo','alice','checkout','place-tea',3);
    SELECT * INTO STRICT run FROM place_order.execution
    WHERE (tenant, actor, cart_id) = ('demo','alice',placed);
    SELECT reference_id INTO STRICT captured FROM public.order_transaction
    WHERE order_id = placed AND reference = 'capture' AND amount = 25.68;
    SELECT reference_id INTO STRICT refunded FROM public.order_transaction
    WHERE order_id = placed AND reference = 'refund' AND amount = -5.68;

    SELECT array_agg(revision || ':' || step || ':' || outcome || ':' || effect_id ORDER BY revision)
    INTO history FROM place_order.transition WHERE execution_id = run.id;
    IF run.state <> 'completed' OR run.revision <> 8 OR run.lease IS NOT NULL
       OR history IS DISTINCT FROM ARRAY[
           '1:stock:confirmed:' || placed,
           '2:order:confirmed:' || placed,
           '3:capture:confirmed:' || captured,
           '4:settlement:confirmed:ordtrx_capture_' || captured,
           '5:refund:confirmed:' || refunded,
           '6:settlement:confirmed:ordtrx_refund_' || refunded,
           '7:fulfillment:created:ful_' || placed,
           '8:fulfillment:confirmed:ful_' || placed
       ] THEN
        RAISE EXCEPTION 'Incorrect PlaceOrder history for % at revision % (%)', placed, run.revision, history;
    END IF;
END $$;

-- Stable, ordered evidence also catches a replacement with the same counts.
SELECT to_jsonb(e) FROM place_order.execution e ORDER BY id;
SELECT to_jsonb(x) FROM place_order.transition x ORDER BY execution_id, revision;
SELECT id, stocked_quantity, reserved_quantity, raw_stocked_quantity FROM public.inventory_level ORDER BY id;
SELECT id, status, updated_at FROM public."order" ORDER BY id;
SELECT id, amount, payment_id FROM public.capture ORDER BY id;
SELECT id, amount, payment_id, status FROM public.refund ORDER BY id;
SELECT id, order_id, amount FROM public.order_transaction ORDER BY id;
SELECT id, shipped_at, delivered_at FROM public.fulfillment ORDER BY id;
SELECT id, trigger_type, resource_id FROM public.notification ORDER BY id;
SELECT command_id, request_key, resource FROM critical.commands ORDER BY command_id;
COMMIT;
