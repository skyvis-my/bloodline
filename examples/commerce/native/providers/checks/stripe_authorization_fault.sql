CREATE SEQUENCE provider_payment.authorization_fault_attempt;
CREATE FUNCTION provider_payment.inject_authorization_failure() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF nextval('provider_payment.authorization_fault_attempt') <= 2 THEN
        RAISE EXCEPTION 'deliberate authorization settlement fault';
    END IF;
    RETURN NEW;
END
$$;
REVOKE EXECUTE ON FUNCTION provider_payment.inject_authorization_failure() FROM PUBLIC;
CREATE TRIGGER provider_authorization_fault AFTER UPDATE OF status ON public.payment_session
FOR EACH ROW WHEN (OLD.status = 'pending_authorization' AND NEW.status = 'authorized')
EXECUTE FUNCTION provider_payment.inject_authorization_failure();
