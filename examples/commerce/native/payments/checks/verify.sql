DO $$
DECLARE
    captured provider_payment.outbox;
    refunded provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT captured FROM provider_payment.outbox
    WHERE operation = 'capture' AND payload->>'payment_reference' = 'recover';
    SELECT * INTO STRICT refunded FROM provider_payment.outbox
    WHERE operation = 'refund' AND payload->>'payment_reference' = 'recover';
    IF captured.state <> 'succeeded' OR refunded.state <> 'succeeded'
       OR captured.attempts <> 2 OR refunded.attempts <> 2
       OR captured.amount <> 25.68 OR refunded.amount <> 5.68
       OR (SELECT count(*) FROM public.order_transaction WHERE order_id = captured.order_id) <> 2
       OR NOT EXISTS (SELECT FROM public.order_transaction
           WHERE reference_id = captured.id AND order_id = captured.order_id AND amount = captured.amount)
       OR NOT EXISTS (SELECT FROM public.order_transaction
           WHERE reference_id = refunded.id AND order_id = captured.order_id AND amount = -refunded.amount)
       OR NOT EXISTS (SELECT FROM public.order_summary WHERE order_id = captured.order_id
           AND totals @> '{"paid_total":25.68,"refunded_total":5.68,"transaction_total":20}'::jsonb) THEN
        RAISE EXCEPTION 'provider replay did not settle exactly one capture and one refund';
    END IF;
    IF NOT EXISTS (SELECT FROM provider_payment.outbox WHERE operation = 'capture'
        AND payload->>'payment_reference' = 'decline' AND state = 'failed'
        AND last_status = 422 AND attempts = 1 AND lease IS NULL)
       OR NOT EXISTS (SELECT FROM provider_payment.outbox WHERE operation = 'capture'
        AND payload->>'payment_reference' = 'retry' AND state = 'pending'
        AND last_status = 503 AND attempts >= 2 AND lease IS NULL)
       OR EXISTS (SELECT FROM public.order_transaction tx JOIN provider_payment.outbox q
           ON q.order_id = tx.order_id WHERE q.state <> 'succeeded') THEN
        RAISE EXCEPTION 'provider decline or retry improperly settled a payment';
    END IF;
    IF has_function_privilege('shop', 'provider_payment.finish(text,uuid,integer)', 'EXECUTE')
       OR has_function_privilege('shop_worker', 'provider_payment.enable()', 'EXECUTE')
       OR has_table_privilege('shop_worker', 'provider_payment.outbox', 'SELECT')
       OR has_table_privilege('shop', 'provider_payment.outbox', 'SELECT') THEN
        RAISE EXCEPTION 'payment roles have direct access outside their allowed operations';
    END IF;
END
$$;

DROP TRIGGER provider_capture_fault ON public.capture;
DROP TRIGGER provider_refund_fault ON public.refund;
DROP FUNCTION provider_payment.inject_commit_failure();
DROP SEQUENCE provider_payment.capture_fault_attempt, provider_payment.refund_fault_attempt;
