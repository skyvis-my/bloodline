DO $$
DECLARE
    auth provider_payment.outbox;
    placed provider_payment.outbox;
    intent text;
BEGIN
    IF has_function_privilege('shop', 'provider_payment.request_void(text,text)', 'EXECUTE')
       OR has_function_privilege('shop_worker', 'provider_payment.request_void(text,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'void request escaped operator boundary';
    END IF;
    SELECT q.* INTO STRICT placed FROM provider_payment.outbox q JOIN public."order" o ON o.id = q.order_id
        WHERE q.operation = 'authorize';
    BEGIN
        PERFORM provider_payment.request_void(placed.tenant, placed.id);
        RAISE EXCEPTION 'accepted cancellation after placement';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    SELECT q.* INTO STRICT auth FROM provider_payment.outbox q JOIN public.payment_session s ON s.id = q.session_id
        WHERE q.operation = 'authorize' AND s.context->>'payment_reference' = 'pi_Abandon';
    IF provider_payment.request_void('other-' || auth.tenant, auth.id) IS NOT NULL THEN
        RAISE EXCEPTION 'cross-tenant cancellation';
    END IF;
    intent := provider_payment.request_void(auth.tenant, auth.id);
    IF intent IS NULL OR provider_payment.request_void(auth.tenant, auth.id) IS DISTINCT FROM intent
       OR NOT EXISTS (SELECT FROM provider_payment.outbox WHERE id = intent AND operation = 'void'
          AND state = 'pending' AND adapter_kind = 'stripe' AND attempts = 0 AND NOT payload ? 'payment_method') THEN
        RAISE EXCEPTION 'void was not queued idempotently';
    END IF;
    BEGIN
        PERFORM provider_payment.require_authorized(auth.tenant, auth.actor, auth.order_id,
            (SELECT (metadata->>'version')::numeric FROM public.cart WHERE id = auth.order_id));
        RAISE EXCEPTION 'checkout did not wait for void';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
END
$$;
