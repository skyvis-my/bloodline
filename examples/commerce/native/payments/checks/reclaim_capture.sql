\ir references.sql

DO $$
DECLARE
    recover provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT recover FROM provider_payment.outbox
    WHERE operation = 'capture' AND payload->>'payment_reference' = current_setting('market.proof_recover');
    IF recover.state <> 'pending' OR recover.lease IS NULL OR recover.attempts <> 1
       OR EXISTS (SELECT FROM public.payment WHERE payment_session_id = recover.session_id)
       OR EXISTS (SELECT FROM public.capture WHERE id = recover.id)
       OR EXISTS (SELECT FROM public.order_transaction WHERE order_id = recover.order_id)
       OR NOT EXISTS (SELECT FROM public.payment_session
           WHERE id = recover.session_id AND status = 'pending_authorization')
       OR NOT EXISTS (SELECT FROM public.payment_collection
           WHERE id = recover.collection_id AND status <> 'completed' AND completed_at IS NULL
             AND coalesce(captured_amount, 0) = 0)
       OR NOT EXISTS (SELECT FROM public.order_summary
           WHERE order_id = recover.order_id AND deleted_at IS NULL
             AND totals @> '{"paid_total":0,"refunded_total":0,"transaction_total":0}'::jsonb)
       OR provider_payment.finish(recover.id, gen_random_uuid(), 200)
       OR provider_payment.finish(recover.id, recover.lease, 200, 'pi_Unrelated')
       OR (SELECT last_value FROM provider_payment.capture_fault_attempt) <> 1 THEN
        RAISE EXCEPTION 'failed capture commit did not preserve its original recoverable intent';
    END IF;
    IF NOT EXISTS (SELECT FROM provider_payment.outbox WHERE operation = 'capture'
        AND payload->>'payment_reference' = current_setting('market.proof_retry') AND state = 'pending'
        AND last_status = 503 AND attempts > 0 AND lease IS NULL) THEN
        RAISE EXCEPTION 'retryable provider response did not reschedule capture';
    END IF;
END
$$;
UPDATE provider_payment.outbox SET available_at = clock_timestamp()
WHERE operation = 'capture' AND payload->>'payment_reference' IN (current_setting('market.proof_recover'), current_setting('market.proof_retry'));
