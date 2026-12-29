\ir references.sql

DO $$
DECLARE
    captured provider_payment.outbox;
    refunded provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT captured FROM provider_payment.outbox
    WHERE operation = 'capture' AND payload->>'payment_reference' = current_setting('market.proof_recover');
    SELECT * INTO STRICT refunded FROM provider_payment.outbox
    WHERE operation = 'refund' AND payload->>'payment_reference' = current_setting('market.proof_recover');
    IF captured.state <> 'succeeded' OR refunded.state <> 'succeeded'
       OR captured.attempts <> 2 OR refunded.attempts <> 2
       OR captured.amount <> 25.68 OR refunded.amount <> 5.68
       OR refunded.order_id <> captured.order_id
       OR NOT EXISTS (
           SELECT FROM public.capture c
           JOIN public.payment p ON p.id = c.payment_id AND p.deleted_at IS NULL
           JOIN public.refund r ON r.payment_id = p.id AND r.deleted_at IS NULL
           JOIN public.payment_collection pc ON pc.id = p.payment_collection_id AND pc.deleted_at IS NULL
           JOIN public.order_payment_collection link ON link.payment_collection_id = pc.id
               AND link.order_id = captured.order_id AND link.deleted_at IS NULL
           WHERE c.id = captured.id AND c.deleted_at IS NULL AND c.amount = captured.amount
             AND r.id = refunded.id AND r.status = 'succeeded' AND r.amount = refunded.amount
             AND p.payment_session_id = captured.session_id AND p.payment_session_id = refunded.session_id
             AND p.amount = captured.amount
             AND pc.id = captured.collection_id AND pc.id = refunded.collection_id
             AND pc.captured_amount = captured.amount AND pc.refunded_amount = refunded.amount)
       OR (SELECT count(*) FROM public.order_transaction WHERE order_id = captured.order_id) <> 2
       OR NOT EXISTS (SELECT FROM public.order_transaction
           WHERE reference = 'capture' AND reference_id = captured.id AND order_id = captured.order_id
             AND amount = captured.amount AND deleted_at IS NULL)
       OR NOT EXISTS (SELECT FROM public.order_transaction
           WHERE reference = 'refund' AND reference_id = refunded.id AND order_id = refunded.order_id
             AND amount = -refunded.amount AND deleted_at IS NULL)
       OR NOT EXISTS (SELECT FROM public.order_summary WHERE order_id = captured.order_id
           AND deleted_at IS NULL AND totals @> jsonb_build_object('paid_total', captured.amount,
               'refunded_total', refunded.amount, 'transaction_total', captured.amount - refunded.amount)) THEN
        RAISE EXCEPTION 'provider replay did not settle exactly one capture and one refund';
    END IF;
    IF NOT EXISTS (SELECT FROM provider_payment.outbox WHERE operation = 'capture'
        AND payload->>'payment_reference' = current_setting('market.proof_decline') AND state = 'failed'
        AND last_status = 422 AND attempts = 1 AND lease IS NULL)
       OR NOT EXISTS (SELECT FROM provider_payment.outbox WHERE operation = 'capture'
        AND payload->>'payment_reference' = current_setting('market.proof_retry') AND state = 'pending'
        AND last_status = 503 AND attempts >= 2 AND lease IS NULL)
       OR EXISTS (SELECT FROM public.order_transaction tx JOIN provider_payment.outbox q
           ON q.order_id = tx.order_id WHERE q.state <> 'succeeded') THEN
        RAISE EXCEPTION 'provider decline or retry improperly settled a payment';
    END IF;
    IF has_function_privilege('shop', 'provider_payment.finish(text,uuid,integer,text)', 'EXECUTE')
       OR has_function_privilege('shop_worker', 'provider_payment.enable(text)', 'EXECUTE')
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
