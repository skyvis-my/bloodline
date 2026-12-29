\ir references.sql

DO $$
DECLARE
    recover provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT recover FROM provider_payment.outbox
    WHERE operation = 'refund' AND payload->>'payment_reference' = current_setting('market.proof_recover');
    IF recover.state <> 'pending' OR recover.lease IS NULL OR recover.attempts <> 1
       OR NOT EXISTS (
           SELECT FROM provider_payment.outbox captured
           JOIN public.capture c ON c.id = captured.id AND c.deleted_at IS NULL
           JOIN public.payment p ON p.id = c.payment_id AND p.deleted_at IS NULL
           JOIN public.refund r ON r.id = recover.id AND r.payment_id = p.id AND r.deleted_at IS NULL
           JOIN public.payment_collection pc ON pc.id = p.payment_collection_id AND pc.deleted_at IS NULL
           JOIN public.order_transaction tx ON tx.reference_id = c.id AND tx.reference = 'capture'
               AND tx.order_id = recover.order_id AND tx.amount = c.amount AND tx.deleted_at IS NULL
           WHERE captured.operation = 'capture' AND captured.state = 'succeeded'
             AND captured.order_id = recover.order_id AND captured.collection_id = recover.collection_id
             AND captured.session_id = recover.session_id AND captured.tenant = recover.tenant
             AND captured.payload->>'payment_reference' = recover.payload->>'payment_reference'
             AND p.payment_session_id = recover.session_id AND pc.id = recover.collection_id
             AND p.captured_at IS NOT NULL AND p.canceled_at IS NULL
             AND c.amount = captured.amount AND pc.captured_amount = c.amount
             AND r.status = 'pending' AND r.amount = recover.amount AND r.amount <= c.amount
             AND coalesce(pc.refunded_amount, 0) = 0
       )
       OR EXISTS (SELECT FROM public.order_transaction WHERE reference_id = recover.id)
       OR provider_payment.finish(recover.id, gen_random_uuid(), 200)
       OR (SELECT last_value FROM provider_payment.refund_fault_attempt) <> 1 THEN
        RAISE EXCEPTION 'failed refund commit did not preserve its original recoverable intent';
    END IF;
END
$$;
UPDATE provider_payment.outbox SET available_at = clock_timestamp()
WHERE operation = 'refund' AND payload->>'payment_reference' = current_setting('market.proof_recover');
