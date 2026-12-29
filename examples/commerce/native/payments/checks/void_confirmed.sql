DO $$
DECLARE
    job provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT job FROM provider_payment.outbox WHERE operation = 'void';
    IF job.state <> 'succeeded' OR job.attempts <> 2 OR job.lease IS NOT NULL
       OR provider_payment.request_void(job.tenant, job.payload->>'authorization_id') IS DISTINCT FROM job.id
       OR NOT EXISTS (SELECT FROM public.payment_session WHERE id = job.session_id AND status = 'canceled')
       OR NOT EXISTS (SELECT FROM public.payment_collection WHERE id = job.collection_id
            AND status = 'canceled' AND authorized_amount = 0 AND raw_authorized_amount = shop.raw(0))
       OR EXISTS (SELECT FROM public."order" WHERE id = job.order_id)
       OR EXISTS (SELECT FROM public.payment WHERE payment_session_id = job.session_id)
       OR EXISTS (SELECT FROM public.order_transaction WHERE order_id = job.order_id)
       OR NOT EXISTS (SELECT FROM place_order.execution e JOIN place_order.transition x ON e.id = x.execution_id
            WHERE e.cart_id = job.order_id AND e.state = 'running' AND x.step = 'void'
              AND x.effect_id = job.id AND x.outcome = 'confirmed') THEN
        RAISE EXCEPTION 'reconciled void failed to release exactly one unspent hold';
    END IF;
    PERFORM provider_payment.protect_authorization_quote(job.tenant, ARRAY[job.order_id]);
END
$$;
