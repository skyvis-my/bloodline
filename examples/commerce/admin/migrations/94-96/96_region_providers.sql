ALTER TABLE market.regions ALTER COLUMN country DROP NOT NULL;
CREATE TABLE market.region_providers (
    tenant text NOT NULL,
    region_id text NOT NULL,
    provider_id text NOT NULL CHECK (provider_id IN ('offline','pp_system_default','pp_pending-auth_pending-auth')),
    PRIMARY KEY (tenant,region_id,provider_id),
    FOREIGN KEY (tenant,region_id) REFERENCES market.regions(tenant,id) ON DELETE CASCADE
);
CREATE VIEW market.store_regions AS
SELECT r.tenant,r.id,jsonb_build_object(
    'id',r.id,'name',r.name,'currency_code',r.currency,'country_code',r.country,
    'payment_providers',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',p.provider_id)
        ORDER BY p.provider_id) FROM market.region_providers p
        WHERE p.tenant=r.tenant AND p.region_id=r.id),'[]'::jsonb)
) AS document FROM market.regions r;

CREATE FUNCTION market.session_response(s market.payment_sessions,p market.payment_collections)
RETURNS jsonb LANGUAGE sql STABLE AS $$
    WITH details AS (
        SELECT jsonb_build_object('id',s.id,'provider_id',s.provider,'status',s.status,
            'currency_code',p.currency,'amount',p.amount/100.0,'data',
            CASE WHEN s.data ? 'client' THEN jsonb_build_object('client',s.data->'client') ELSE '{}'::jsonb END) doc
    )
    SELECT jsonb_build_object('payment_collection',jsonb_build_object('id',p.id,'amount',p.amount/100.0,
            'currency_code',p.currency,'payment_sessions',jsonb_build_array(doc)),
        'payment_session',doc||jsonb_build_object('collection_id',s.collection_id,'provider',s.provider,
            'version',p.version,'currency',p.currency,'amount',p.amount))
    FROM details
$$;

CREATE FUNCTION market.begin_authorization(scope text, session_key text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM market.current_sessions s
      JOIN market.payment_collections p ON p.tenant=s.tenant AND p.id=s.collection_id
      JOIN market.carts c ON c.tenant=p.tenant AND c.id=p.cart_id AND c.version=p.version
      JOIN market.region_providers r ON r.tenant=c.tenant AND r.region_id=c.region_id AND r.provider_id=s.provider
      WHERE s.tenant=scope AND s.id=session_key AND s.provider IN ('pp_system_default','pp_pending-auth_pending-auth')
        AND s.status='pending' AND NOT c.completed
      FOR SHARE OF c,r FOR UPDATE OF s;
    IF NOT FOUND OR EXISTS (SELECT FROM market.payment_captures k
        WHERE k.tenant=scope AND k.session_id=session_key) THEN
        RAISE EXCEPTION 'Session unavailable for authorization';
    END IF;
    UPDATE market.payment_sessions SET status=CASE WHEN provider='pp_system_default' THEN 'authorized' ELSE 'pending_authorization' END
      WHERE tenant=scope AND id=session_key;
END
$$;

CREATE VIEW market.pending_orders AS
SELECT o.tenant,o.id,s.id AS session_id,
  jsonb_build_object('payment_status',CASE WHEN s.status='authorized' THEN 'authorized' ELSE 'awaiting' END,
    'payment_collections',jsonb_build_array(jsonb_build_object('id',p.id,'amount',p.amount/100.0,
      'payment_sessions',jsonb_build_array(jsonb_build_object('id',s.id,'status',s.status,'provider_id',s.provider)),
      'payments',CASE WHEN s.status='authorized' THEN jsonb_build_array(jsonb_build_object(
        'id',s.id,'amount',p.amount/100.0,'currency_code',p.currency,'payment_session_id',s.id))
        ELSE '[]'::jsonb END))) AS summary
FROM market.orders o
JOIN market.carts c ON c.tenant=o.tenant AND c.id=o.id AND c.completed
JOIN market.payment_collections p ON p.tenant=c.tenant AND p.cart_id=c.id AND p.version=c.version-1
JOIN market.current_sessions s ON s.tenant=p.tenant AND s.collection_id=p.id
WHERE s.provider='pp_pending-auth_pending-auth';

CREATE FUNCTION market.confirm_pending_payment(scope text, session_key text, unit text, major_amount numeric)
RETURNS text LANGUAGE sql AS $$
    UPDATE market.payment_sessions s
       SET data=s.data||'{"payment_received":true}'::jsonb
      FROM market.payment_collections p JOIN market.pending_orders v
        ON v.tenant=p.tenant AND v.id=p.cart_id
      JOIN market.orders o ON o.tenant=v.tenant AND o.id=v.id
     WHERE s.tenant=scope AND s.id=session_key AND s.tenant=p.tenant
       AND s.collection_id=p.id AND v.session_id=s.id AND o.status<>'cancelled'
       AND p.currency=unit AND p.amount=major_amount*100 AND s.status='pending_authorization'
    RETURNING s.id
$$;
REVOKE EXECUTE ON FUNCTION market.confirm_pending_payment(text,text,text,numeric) FROM PUBLIC;

CREATE FUNCTION market.confirm_cart_payment(scope text, session_key text, unit text, major_amount numeric)
RETURNS text LANGUAGE sql AS $$
    UPDATE market.payment_sessions s SET data=s.data||'{"payment_received":true}'::jsonb
      FROM market.payment_collections p JOIN market.carts c
        ON c.tenant=p.tenant AND c.id=p.cart_id AND c.version=p.version
     WHERE s.tenant=scope AND s.id=session_key AND s.tenant=p.tenant AND s.collection_id=p.id
       AND NOT c.completed AND s.retired_at IS NULL AND s.provider='pp_pending-auth_pending-auth'
       AND p.currency=unit AND p.amount=major_amount*100 AND s.status='pending'
    RETURNING s.id
$$;
REVOKE EXECUTE ON FUNCTION market.confirm_cart_payment(text,text,text,numeric) FROM PUBLIC;
