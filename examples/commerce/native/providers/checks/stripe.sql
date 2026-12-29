DO $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM provider_payment.outbox WHERE operation = 'capture'
          AND payload->>'payment_reference' = 'pi_Attempt_secret_fixture'
          AND adapter_kind = 'stripe' AND state = 'failed' AND last_status = 422 AND attempts = 1
    ) OR EXISTS (
        SELECT FROM provider_payment.outbox
        WHERE payload->>'payment_reference' IN ('pi_Recover', 'pi_Decline', 'pi_Retry')
          AND adapter_kind IS DISTINCT FROM 'stripe'
    ) THEN
        RAISE EXCEPTION 'Stripe outbox did not validate the reference and retain its adapter';
    END IF;
END
$$;
