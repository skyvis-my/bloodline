BEGIN;
DO $$
BEGIN
    IF (SELECT last_value FROM critical.retry_attempts) <> 2
        OR (SELECT last_value FROM critical.retry_exhausted) <> 4
        OR EXISTS (SELECT FROM critical.commands WHERE request_key='retry-exhausted')
        OR (SELECT count(*) FROM critical.responses r JOIN public.cart c
            ON c.metadata->>'tenant'=r.tenant AND c.metadata->>'subject'=r.subject
            AND c.id=r.body::jsonb#>>'{cart,id}'
            WHERE r.request_key='cart-retry' AND r.resource='/store/carts') <> 1
    THEN RAISE EXCEPTION 'Retry budget, rollback or response evidence mismatch'; END IF;

    IF (SELECT count(*) FROM critical.commands c JOIN critical.journal j USING(command_id)
        JOIN critical.responses r ON (r.tenant,r.subject,r.operation,r.request_key)=
            (c.tenant,c.subject,c.operation,c.request_key)
        WHERE c.request_key='coverage-cart' AND c.tenant='demo' AND c.subject='alice') <> 1
    THEN RAISE EXCEPTION 'Concurrent carts must commit one receipt, journal and snapshot'; END IF;

    UPDATE critical.responses SET recorded_at=now()-interval '31 days' WHERE request_key='cart-retry';
    IF critical.purge_responses(1) <> 1 OR NOT EXISTS
        (SELECT FROM critical.commands WHERE request_key='cart-retry')
        OR has_function_privilege('shop','critical.purge_responses(integer)','EXECUTE')
    THEN RAISE EXCEPTION 'Owner-only response expiry must preserve the receipt'; END IF;
END $$;
ROLLBACK;
