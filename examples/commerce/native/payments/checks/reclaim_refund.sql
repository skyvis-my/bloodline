DO $$
DECLARE
    recover provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT recover FROM provider_payment.outbox
    WHERE operation = 'refund' AND payload->>'payment_reference' = 'recover';
    IF recover.state <> 'pending' OR recover.lease IS NULL OR recover.attempts <> 1
       OR NOT EXISTS (SELECT FROM public.refund WHERE id = recover.id AND status = 'pending')
       OR EXISTS (SELECT FROM public.order_transaction WHERE reference_id = recover.id)
       OR EXISTS (SELECT FROM public.payment_collection WHERE id = recover.collection_id AND refunded_amount > 0)
       OR provider_payment.finish(recover.id, gen_random_uuid(), 200)
       OR (SELECT last_value FROM provider_payment.refund_fault_attempt) <> 1 THEN
        RAISE EXCEPTION 'failed refund commit did not preserve its original recoverable intent';
    END IF;
END
$$;
UPDATE provider_payment.outbox SET available_at = clock_timestamp()
WHERE operation = 'refund' AND payload->>'payment_reference' = 'recover';
