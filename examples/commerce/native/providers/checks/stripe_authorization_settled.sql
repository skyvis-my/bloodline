DO $$
DECLARE
    authorized provider_payment.outbox;
BEGIN
    SELECT * INTO STRICT authorized FROM provider_payment.outbox WHERE operation = 'authorize';
    IF authorized.adapter_kind <> 'stripe' OR authorized.state <> 'succeeded' OR authorized.attempts <> 3
       OR authorized.lease IS NOT NULL OR authorized.amount <> 25.68
       OR NOT EXISTS (
           SELECT FROM public.cart cart
           JOIN public.cart_payment_collection link ON link.cart_id = cart.id AND link.deleted_at IS NULL
           JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
           JOIN public.payment_session s ON s.payment_collection_id = c.id AND s.deleted_at IS NULL
           WHERE cart.id = authorized.order_id AND cart.completed_at IS NULL AND cart.deleted_at IS NULL
             AND cart.metadata->>'tenant' = authorized.tenant AND cart.metadata->>'subject' = authorized.actor
             AND c.id = authorized.collection_id
             AND c.metadata @> jsonb_build_object('cart_id', cart.id, 'tenant', authorized.tenant,
                                                   'subject', authorized.actor)
             AND s.id = authorized.session_id AND s.status = 'authorized' AND s.authorized_at IS NOT NULL
             AND s.context = '{"adapter_kind":"stripe","payment_reference":"pi_Recover"}'::jsonb AND s.data = '{}'::jsonb
             AND c.status = 'authorized' AND c.authorized_amount = authorized.amount AND coalesce(c.captured_amount,0) = 0
       )
       OR EXISTS (SELECT FROM public."order" WHERE id = authorized.order_id)
       OR EXISTS (SELECT FROM public.payment WHERE payment_session_id = authorized.session_id)
       OR EXISTS (SELECT FROM public.order_transaction WHERE order_id = authorized.order_id)
       OR (SELECT last_value FROM provider_payment.authorization_fault_attempt) <> 3 THEN
        RAISE EXCEPTION 'Stripe authorization did not recover one unspent hold before placement';
    END IF;
END
$$;

DROP TRIGGER provider_authorization_fault ON public.payment_session;
DROP FUNCTION provider_payment.inject_authorization_failure();
DROP SEQUENCE provider_payment.authorization_fault_attempt;
