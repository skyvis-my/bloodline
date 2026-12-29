\ir references.sql

-- The worker dispatches by operation. Reject inconsistent requests before leasing.
DO $$
DECLARE
    rejected_by text;
BEGIN
    UPDATE provider_payment.outbox SET payload = payload || '{"operation":"refund"}'::jsonb
    WHERE operation = 'capture' AND payload->>'payment_reference' = current_setting('market.proof_recover');
    RAISE EXCEPTION 'expected the database to reject a mismatched capture operation';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS rejected_by = CONSTRAINT_NAME;
    IF rejected_by IS DISTINCT FROM 'payment_operation_matches_payload' THEN RAISE; END IF;
END
$$;

CREATE SEQUENCE provider_payment.capture_fault_attempt;
CREATE SEQUENCE provider_payment.refund_fault_attempt;
CREATE FUNCTION provider_payment.inject_commit_failure() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM provider_payment.outbox q WHERE q.id = NEW.id
        AND q.payload->>'payment_reference' = TG_ARGV[1])
       AND nextval(TG_ARGV[0]::regclass) = 1 THEN
        RAISE EXCEPTION 'deliberate payment ledger fault';
    END IF;
    RETURN NEW;
END
$$;
REVOKE EXECUTE ON FUNCTION provider_payment.inject_commit_failure() FROM PUBLIC;

CREATE TRIGGER provider_capture_fault AFTER INSERT ON public.capture
FOR EACH ROW EXECUTE FUNCTION provider_payment.inject_commit_failure('provider_payment.capture_fault_attempt', :'recover_reference');
CREATE TRIGGER provider_refund_fault AFTER UPDATE OF status ON public.refund
FOR EACH ROW WHEN (NEW.status = 'succeeded')
EXECUTE FUNCTION provider_payment.inject_commit_failure('provider_payment.refund_fault_attempt', :'recover_reference');
