-- Run after the generic payment proof, while its retry is unresolved.
BEGIN;
DO $$
DECLARE
    q provider_payment.outbox;
    old_token uuid;
    token uuid;
    worker_token uuid := gen_random_uuid();
BEGIN
    IF EXISTS (
        SELECT FROM (VALUES ('shop'), ('shop_worker')) AS r(role_name)
        WHERE has_function_privilege(role_name, 'provider_payment.claim_review(text,text)', 'EXECUTE')
           OR has_function_privilege(role_name, 'provider_payment.resolve_review(text,text,uuid,text,text,text)', 'EXECUTE')
           OR has_function_privilege(role_name, 'provider_payment.settle(text,uuid,integer,text,name)', 'EXECUTE')
           OR has_table_privilege(role_name, 'provider_payment.review_log', 'INSERT,UPDATE,DELETE')
           OR has_table_privilege(role_name, 'provider_payment.reconciliation', 'SELECT')
    ) THEN RAISE EXCEPTION 'review access escaped the operator boundary'; END IF;

    SELECT * INTO STRICT q FROM provider_payment.outbox
    WHERE operation = 'capture' AND payload->>'payment_reference' = 'retry' AND state = 'pending';
    UPDATE provider_payment.outbox SET first_attempt_at = statement_timestamp() - interval '5 minutes',
        lease = worker_token, available_at = clock_timestamp() + interval '30 seconds' WHERE id = q.id;
    IF provider_payment.claim_review(q.tenant, q.id) IS NOT NULL
       OR NOT EXISTS (SELECT FROM provider_payment.reconciliation WHERE id = q.id AND escalated
          AND age = interval '5 minutes' AND NOT claimable AND review_owner IS NULL) THEN
        RAISE EXCEPTION 'live delivery lease or escalation ignored';
    END IF;
    UPDATE provider_payment.outbox SET available_at = statement_timestamp() - interval '1 second' WHERE id = q.id;
    IF provider_payment.claim_review('wrong-' || q.tenant, q.id) IS NOT NULL THEN
        RAISE EXCEPTION 'wrong tenant claimed a payment';
    END IF;
    old_token := provider_payment.claim_review(q.tenant, q.id);
    IF old_token IS NULL OR provider_payment.claim_review(q.tenant, q.id) IS NOT NULL
       OR provider_payment.finish(q.id, worker_token, 200) OR provider_payment.finish(q.id, old_token, 200)
       OR NOT EXISTS (SELECT FROM provider_payment.reconciliation WHERE id = q.id
          AND review_owner = session_user AND NOT claimable AND escalated) THEN
        RAISE EXCEPTION 'operator claim did not fence delivery';
    END IF;

    UPDATE provider_payment.outbox SET available_at = statement_timestamp() - interval '1 second' WHERE id = q.id;
    IF EXISTS (SELECT FROM provider_payment.take('generic') WHERE intent_id = q.id)
       OR provider_payment.resolve_review(q.tenant, q.id, old_token, 'confirmed', 'expired') THEN
        RAISE EXCEPTION 'expired review was delivered or settled';
    END IF;
    token := provider_payment.claim_review(q.tenant, q.id);
    IF token IS NULL OR token = old_token
       OR provider_payment.resolve_review(q.tenant, q.id, old_token, 'confirmed', 'stale')
       OR provider_payment.resolve_review(q.tenant, q.id, token, 'unknown', 'timeout')
       OR provider_payment.resolve_review(q.tenant, q.id, token, 'no_effect', '')
       OR provider_payment.resolve_review('wrong-' || q.tenant, q.id, token, 'confirmed', 'wrong')
       OR EXISTS (SELECT FROM public.order_transaction WHERE order_id = q.order_id) THEN
        RAISE EXCEPTION 'stale, ambiguous or unsupported resolution';
    END IF;

    UPDATE provider_payment.outbox SET review_owner = 'other_operator' WHERE id = q.id;
    IF provider_payment.resolve_review(q.tenant, q.id, token, 'confirmed', 'another-login') THEN
        RAISE EXCEPTION 'another login could resolve the claim';
    END IF;
    UPDATE provider_payment.outbox SET review_owner = session_user WHERE id = q.id;

    -- Simulate interrupted local settlement, including rollback of its audit.
    BEGIN
        IF NOT provider_payment.resolve_review(q.tenant, q.id, token, 'no_effect', 'case-1') THEN
            RAISE EXCEPTION 'verified no-effect resolution refused';
        END IF;
        IF NOT EXISTS (SELECT FROM public.payment_session WHERE id = q.session_id AND status = 'error')
           OR EXISTS (SELECT FROM public.order_transaction WHERE order_id = q.order_id) THEN
            RAISE EXCEPTION 'verified no-effect outcome posted money or failed to close';
        END IF;
        RAISE SQLSTATE 'T0001';
    EXCEPTION WHEN SQLSTATE 'T0001' THEN NULL;
    END;

    IF NOT provider_payment.resolve_review(q.tenant, q.id, token, 'confirmed', 'case-2') THEN
        RAISE EXCEPTION 'interrupted review was not recoverable';
    END IF;
    IF provider_payment.resolve_review(q.tenant, q.id, token, 'confirmed', 'case-2')
       OR provider_payment.claim_review(q.tenant, q.id) IS NOT NULL
       OR EXISTS (SELECT FROM provider_payment.reconciliation WHERE id = q.id)
       OR NOT EXISTS (SELECT FROM provider_payment.outbox WHERE id = q.id AND state = 'succeeded'
          AND last_status = q.last_status AND attempts = q.attempts)
       OR (SELECT count(*) FROM provider_payment.review_log WHERE intent_id = q.id) <> 3
       OR NOT EXISTS (SELECT FROM provider_payment.review_log WHERE intent_id = q.id
          AND reviewer = session_user AND decision = 'confirmed' AND evidence_ref = 'case-2')
       OR (SELECT count(*) FROM public.order_transaction WHERE order_id = q.order_id
          AND reference = 'capture' AND reference_id = q.id AND amount = q.amount) <> 1 THEN
        RAISE EXCEPTION 'resolution replay, ledger or audit mismatch';
    END IF;
END
$$;
ROLLBACK;
