CREATE TEMP TABLE imported_collections ON COMMIT DROP AS
SELECT p.*,c.subject,
    (o.id IS NOT NULL AND p.version = c.version-1
     AND p.currency = o.currency AND p.amount = (o.quote->>'total')::numeric) AS on_order
FROM market.payment_collections p
JOIN market.carts c ON c.tenant=p.tenant AND c.id=p.cart_id
LEFT JOIN market.orders o ON o.tenant=p.tenant AND o.id=p.cart_id;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM imported_collections p
    WHERE p.id COLLATE "C" !~ '^paycol_[0-9a-f]{32}$' OR p.manual OR p.requested_by IS NOT NULL OR p.currency<>'usd'
), 'Unsupported legacy payment collection identifier, manual collection or currency');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.payment_sessions s JOIN imported_collections p USING(tenant)
    WHERE p.id=s.collection_id AND (
        s.id COLLATE "C" !~ '^paysess_[0-9a-f]{32}$'
        OR s.provider NOT IN ('offline','pp_system_default') OR s.retired_at IS NOT NULL
        OR s.status NOT IN ('pending','authorized')
        OR (s.status='authorized' AND NOT p.on_order)
        OR (s.data IS NOT NULL AND s.data <> '{}'))
), 'Unsupported legacy payment session identifier, provider, data or state');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.payment_captures k
    LEFT JOIN imported_collections p ON p.tenant=k.tenant AND p.id=k.collection_id
    LEFT JOIN market.payment_sessions s ON s.tenant=k.tenant AND s.id=k.session_id AND s.collection_id=k.collection_id
    LEFT JOIN market.orders o ON o.tenant=p.tenant AND o.id=p.cart_id
    WHERE s.id IS NULL OR NOT coalesce(p.on_order,false) OR k.amount<=0 OR k.amount<>p.amount
        OR k.currency<>p.currency OR o.status='cancelled'
        OR k.provider NOT IN ('offline','pp_system_default')
), 'A capture is unlinked, partial, non-offline, in a different currency or on a canceled order');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.refunds r
    LEFT JOIN market.payment_captures k ON k.tenant=r.tenant AND k.session_id=r.session_id
    LEFT JOIN imported_collections p ON p.tenant=k.tenant AND p.id=k.collection_id AND p.cart_id=r.order_id
    WHERE p.id IS NULL OR r.currency<>p.currency OR r.amount<=0
       OR r.created_at<coalesce(k.captured_at,k.created_at)
) AND NOT EXISTS (
    SELECT FROM market.refunds r
    JOIN market.payment_captures k ON k.tenant=r.tenant AND k.session_id=r.session_id
    GROUP BY k.tenant,k.id,k.amount HAVING sum(r.amount)>k.amount
), 'A refund does not reconcile to a captured payment');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.orders o
    WHERE o.payment='authorized' AND NOT EXISTS (
        SELECT FROM imported_collections p
        JOIN market.payment_sessions s ON s.tenant=p.tenant AND s.collection_id=p.id
        LEFT JOIN market.payment_captures k ON k.tenant=p.tenant AND k.session_id=s.id
        WHERE p.on_order AND p.tenant=o.tenant AND p.cart_id=o.id
          AND (s.status='authorized' OR k.id IS NOT NULL))
), 'Authorized order lacks evidence of a linked authorized or captured session');

INSERT INTO public.payment_collection (id,currency_code,amount,raw_amount,authorized_amount,raw_authorized_amount,
    captured_amount,raw_captured_amount,refunded_amount,raw_refunded_amount,created_at,updated_at,
    completed_at,status,metadata)
SELECT p.id,p.currency,p.amount::numeric/100,shop.raw(p.amount::numeric/100),
    CASE WHEN k.id IS NOT NULL OR s.status='authorized' THEN p.amount::numeric/100 END,
    CASE WHEN k.id IS NOT NULL OR s.status='authorized' THEN shop.raw(p.amount::numeric/100) END,
    k.amount::numeric/100,shop.raw(k.amount::numeric/100),
    refunded.amount/100,shop.raw(refunded.amount/100),
    p.created_at,greatest(p.created_at,s.created_at,k.created_at,refunded.last_at),
    coalesce(k.captured_at,k.created_at),
    CASE WHEN k.id IS NOT NULL THEN 'completed' WHEN s.status='authorized' THEN 'authorized' ELSE 'not_paid' END,
    jsonb_build_object('tenant',p.tenant,'subject',p.subject,'cart_id',p.cart_id,'version',p.version)
FROM imported_collections p
LEFT JOIN market.payment_sessions s ON s.tenant=p.tenant AND s.collection_id=p.id
LEFT JOIN market.payment_captures k ON k.tenant=p.tenant AND k.session_id=s.id
CROSS JOIN LATERAL (
    SELECT sum(amount) AS amount,max(created_at) AS last_at
    FROM market.refunds r WHERE r.tenant=p.tenant AND r.session_id=s.id
) refunded;

INSERT INTO public.cart_payment_collection (id,cart_id,payment_collection_id,created_at,updated_at)
SELECT id,cart_id,id,created_at,created_at FROM imported_collections;

INSERT INTO public.order_payment_collection (id,order_id,payment_collection_id,created_at,updated_at)
SELECT 'mgopc_' || id,cart_id,id,created_at,created_at FROM imported_collections WHERE on_order;

INSERT INTO public.payment_session (id,currency_code,amount,raw_amount,provider_id,status,authorized_at,
    payment_collection_id,metadata,created_at,updated_at)
SELECT s.id,p.currency,p.amount::numeric/100,shop.raw(p.amount::numeric/100),
    'pp_system_default',CASE WHEN k.id IS NOT NULL THEN 'authorized' ELSE s.status END,
    CASE WHEN k.id IS NOT NULL THEN coalesce(k.captured_at,k.created_at)
         WHEN s.status='authorized' THEN s.created_at END,
    p.id,native.metadata,s.created_at,greatest(s.created_at,k.created_at)
FROM market.payment_sessions s
JOIN imported_collections p ON p.tenant=s.tenant AND p.id=s.collection_id
JOIN public.payment_collection native ON native.id=p.id
LEFT JOIN market.payment_captures k ON k.tenant=s.tenant AND k.session_id=s.id;

INSERT INTO public.payment (id,amount,raw_amount,currency_code,provider_id,captured_at,
    payment_collection_id,payment_session_id,created_at,updated_at)
SELECT 'pay_' || k.session_id,k.amount::numeric/100,shop.raw(k.amount::numeric/100),k.currency,
    'pp_system_default',coalesce(k.captured_at,k.created_at),k.collection_id,k.session_id,k.created_at,k.created_at
FROM market.payment_captures k;

INSERT INTO public.capture (id,amount,raw_amount,payment_id,created_at,updated_at,created_by)
SELECT shop.pid(tenant,id),amount::numeric/100,shop.raw(amount::numeric/100),'pay_' || session_id,
    coalesce(captured_at,created_at),coalesce(captured_at,created_at),created_by
FROM market.payment_captures;

INSERT INTO public.refund (id,amount,raw_amount,payment_id,status,created_at,updated_at,note)
SELECT shop.pid(tenant,id),amount::numeric/100,shop.raw(amount::numeric/100),'pay_' || session_id,
    'succeeded',created_at,created_at,reason
FROM market.refunds;

DO $$
DECLARE
    entry record;
BEGIN
    FOR entry IN SELECT p.cart_id,c.* FROM market.payment_captures c
                 JOIN imported_collections p ON p.tenant=c.tenant AND p.id=c.collection_id
                 ORDER BY c.tenant,c.id LOOP
        PERFORM shop.settle(entry.cart_id,'capture',shop.pid(entry.tenant,entry.id),entry.amount::numeric/100);
    END LOOP;
    FOR entry IN SELECT * FROM market.refunds ORDER BY created_at,tenant,id LOOP
        PERFORM shop.settle(entry.order_id,'refund',shop.pid(entry.tenant,entry.id),entry.amount::numeric/100);
    END LOOP;
END $$;

-- Settle recreates the amount ledger. Use source timestamps on its entries.
UPDATE public.order_transaction t SET created_at=c.created_at,updated_at=c.updated_at
FROM public.capture c WHERE t.reference='capture' AND t.reference_id=c.id;
UPDATE public.order_transaction t SET created_at=r.created_at,updated_at=r.updated_at
FROM public.refund r WHERE t.reference='refund' AND t.reference_id=r.id;
