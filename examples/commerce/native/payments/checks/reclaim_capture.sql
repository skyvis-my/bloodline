DO $$
DECLARE
    recover provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT recover FROM provider_payment.outbox
    WHERE operation = 'capture' AND payload->>'payment_reference' = 'recover';
    IF recover.state <> 'pending' OR recover.lease IS NULL OR recover.attempts <> 1
       OR EXISTS (SELECT FROM public.payment WHERE payment_session_id = recover.session_id)
       OR EXISTS (SELECT FROM public.order_transaction WHERE order_id = recover.order_id)
       OR provider_payment.finish(recover.id, gen_random_uuid(), 200)
       OR (SELECT last_value FROM provider_payment.capture_fault_attempt) <> 1 THEN
        RAISE EXCEPTION 'failed capture commit did not preserve its original recoverable intent';
    END IF;
    IF NOT EXISTS (SELECT FROM provider_payment.outbox WHERE operation = 'capture'
        AND payload->>'payment_reference' = 'retry' AND state = 'pending'
        AND last_status = 503 AND attempts > 0 AND lease IS NULL) THEN
        RAISE EXCEPTION 'retryable provider response did not reschedule capture';
    END IF;
END
$$;
UPDATE provider_payment.outbox SET available_at = clock_timestamp()
WHERE operation = 'capture' AND payload->>'payment_reference' IN ('recover', 'retry');
