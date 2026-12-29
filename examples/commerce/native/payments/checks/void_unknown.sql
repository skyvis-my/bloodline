DO $$
DECLARE
    job provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT job FROM provider_payment.outbox WHERE operation = 'void';
    IF job.state <> 'pending' OR job.attempts <> 1 OR job.last_status IS DISTINCT FROM 503
       OR NOT EXISTS (SELECT FROM public.payment_session WHERE id = job.session_id AND status = 'authorized')
       OR NOT EXISTS (SELECT FROM provider_payment.reconciliation WHERE id = job.id AND claimable)
       OR NOT EXISTS (SELECT FROM place_order.execution WHERE cart_id = job.order_id AND state = 'unknown') THEN
        RAISE EXCEPTION 'lost response released authorization or hid uncertainty';
    END IF;
    BEGIN
        PERFORM provider_payment.protect_authorization_quote(job.tenant, ARRAY[job.order_id]);
        RAISE EXCEPTION 'unknown void released quote';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    UPDATE provider_payment.outbox SET available_at = clock_timestamp(),
        first_attempt_at = clock_timestamp() - interval '25 hours' WHERE id = job.id;
END
$$;
