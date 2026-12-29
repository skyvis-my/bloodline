DO $$
DECLARE
    declined place_order.execution;
    uncertain place_order.execution;
BEGIN
    SELECT e.* INTO STRICT declined FROM place_order.execution e JOIN provider_payment.outbox q
        ON (e.tenant,e.cart_id) = (q.tenant,q.order_id)
        WHERE q.operation = 'capture' AND q.payload->>'payment_reference' = 'decline';
    SELECT e.* INTO STRICT uncertain FROM place_order.execution e JOIN provider_payment.outbox q
        ON (e.tenant,e.cart_id) = (q.tenant,q.order_id)
        WHERE q.operation = 'capture' AND q.payload->>'payment_reference' = 'retry';
    IF declined.state <> 'compensated' OR declined.lease IS NOT NULL
       OR NOT EXISTS (SELECT FROM public."order" WHERE id = declined.cart_id AND canceled_at IS NOT NULL)
       OR (SELECT count(*) FROM public.notification WHERE resource_id = declined.cart_id
              AND trigger_type = 'order.cancelled') <> 1
       OR uncertain.state <> 'unknown' OR uncertain.lease IS NOT NULL
       OR EXISTS (SELECT FROM place_order.transition WHERE execution_id = uncertain.id AND step = 'compensation')
       OR NOT EXISTS (SELECT FROM public."order" WHERE id = uncertain.cart_id AND canceled_at IS NULL)
       OR has_table_privilege('recovery_operator','place_order.execution','UPDATE')
       OR has_function_privilege('recovery_operator','place_order.advance(text,text,text,bigint,text,text,text)','EXECUTE') THEN
        RAISE EXCEPTION 'Recovery operator did not preserve payment uncertainty or claim boundaries';
    END IF;
END $$;
