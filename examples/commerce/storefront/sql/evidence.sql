DO $$
BEGIN
    IF (SELECT count(*) FROM market.payment_captures) <> 1
       OR (SELECT sum(amount) FROM market.refunds) IS DISTINCT FROM 2001
       OR (SELECT sum(amount) FROM market.refunds WHERE session_id IS NOT NULL) IS DISTINCT FROM 2000
       OR (SELECT count(*) FROM market.group_members WHERE tenant='demo' AND group_id='club' AND subject='alice') <> 1
       OR (SELECT count(*) FROM market.campaign_promotions WHERE tenant='demo' AND campaign_id='spring' AND promotion_id='TEA25') <> 1
       OR (SELECT rate FROM market.zones WHERE tenant='demo' AND id='home') IS DISTINCT FROM 600
       OR (SELECT value FROM market.translations WHERE tenant='demo' AND id='welcome') IS DISTINCT FROM 'Welcome'
    THEN RAISE EXCEPTION 'Admin mutation or rollback evidence mismatch'; END IF;
    IF EXISTS (SELECT FROM critical.commands c LEFT JOIN critical.journal j
        USING (command_id,tenant,subject,operation,resource) WHERE j.seq IS NULL)
    THEN RAISE EXCEPTION 'Missing or mismatched command journal'; END IF;
    IF has_table_privilege('shop','market.credit_activities','UPDATE,DELETE,TRUNCATE')
       OR has_table_privilege('shop','critical.commands','UPDATE,DELETE,TRUNCATE')
       OR has_table_privilege('shop','critical.journal','UPDATE,DELETE,TRUNCATE')
    THEN RAISE EXCEPTION 'Mutable command or credit evidence'; END IF;
    IF has_table_privilege('shop','market.country_catalog','INSERT,UPDATE,DELETE,TRUNCATE')
       OR NOT has_table_privilege('shop','market.country_catalog','SELECT')
    THEN RAISE EXCEPTION 'Country reference data must be read-only for shop'; END IF;
    IF has_table_privilege('shop','market.currency_catalog','INSERT,UPDATE,DELETE,TRUNCATE')
       OR NOT has_table_privilege('shop','market.currency_catalog','SELECT')
    THEN RAISE EXCEPTION 'Currency reference data must be read-only for shop'; END IF;
    IF has_table_privilege('shop','market.session_reversals','INSERT,UPDATE,DELETE,TRUNCATE')
       OR has_function_privilege('shop','market.reverse_cart_payment(text,text,text,text,numeric)','EXECUTE')
       OR NOT has_table_privilege('shop','market.session_reversals','SELECT')
    THEN RAISE EXCEPTION 'Only the provider adapter may record pre-order reversals'; END IF;
    IF has_table_privilege('shop','market.payment_captures','UPDATE,DELETE,TRUNCATE')
       OR NOT has_table_privilege('shop','market.payment_captures','SELECT')
       OR NOT has_table_privilege('shop','market.payment_captures','INSERT')
    THEN RAISE EXCEPTION 'Capture evidence must be append-only for shop'; END IF;
    IF (SELECT count(*) FROM critical.commands WHERE request_key='stock-test') <> 1
       OR (SELECT count(*) FROM critical.journal WHERE resource='/admin/products/mint/stock') <> 2
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='mint') IS DISTINCT FROM 9
       OR (SELECT count(*) FROM critical.commands WHERE operation='checkout') <> 2
    THEN RAISE EXCEPTION 'Critical mutation replay or rollback mismatch'; END IF;
    IF (SELECT count(*) FROM market.orders) <> 3
       OR (SELECT count(*) FROM market.receipts) <> 2
       OR (SELECT count(*) FROM market.carts WHERE completed) <> 3
       OR (SELECT count(*) FROM market.audit) <> 6
       OR (SELECT count(*) FROM market.outbox) <> 6
       OR (SELECT count(*) FROM market.orders o
           JOIN market.receipts r ON (o.tenant,o.id,o.subject)=(r.tenant,r.cart_id,r.subject)
           JOIN market.carts c ON (o.tenant,o.id)=(c.tenant,c.id)
           WHERE c.completed AND c.version=r.expected+1 AND o.payment='pending'
             AND o.quote=c.quote AND o.details=c.details) <> 2
       OR EXISTS (SELECT tenant,order_id,action FROM market.audit
                  EXCEPT ALL SELECT tenant,order_id,kind FROM market.outbox)
    THEN RAISE EXCEPTION 'Missing or duplicated checkout evidence'; END IF;

    IF (SELECT count(*) FROM market.orders WHERE status='delivered' AND quote->>'total'='2568') <> 1
       OR (SELECT count(*) FROM market.orders WHERE status='cancelled') <> 1
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='tea') IS DISTINCT FROM 97
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='mug') IS DISTINCT FROM 1
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='mint') IS DISTINCT FROM 9
       OR (SELECT stock FROM market.products WHERE tenant='second' AND id='tea') IS DISTINCT FROM 5
    THEN RAISE EXCEPTION 'Price, lifecycle or inventory mismatch'; END IF;
    IF NOT EXISTS (SELECT FROM market.claims WHERE tenant='demo' AND status='withdrawn' AND version=17 AND actions='[]')
       OR NOT EXISTS (SELECT FROM market.exchanges WHERE tenant='demo' AND status='withdrawn' AND version=14 AND actions='[]')
    THEN RAISE EXCEPTION 'Draft edit rollback or version mismatch'; END IF;
    IF NOT EXISTS (SELECT FROM market.returns WHERE tenant='demo' AND status='received' AND received_at IS NOT NULL AND jsonb_array_length(actions)=3)
    THEN RAISE EXCEPTION 'Missing receipt decisions'; END IF;
    IF NOT EXISTS (SELECT FROM market.drafts d JOIN market.orders o ON o.tenant=d.tenant AND o.id=d.order_id
                   WHERE d.status='completed' AND d.version=21 AND o.items=d.items AND o.subject='alice'
                     AND o.quote->>'subtotal'='2000' AND o.quote->>'discount'='500' AND o.quote->>'shipping'='400'
                     AND o.quote->>'total'='1975' AND o.details->>'draft_id'=d.id)
       OR EXISTS (SELECT FROM critical.commands WHERE request_key='draft-stock')
       OR NOT EXISTS (SELECT FROM critical.commands WHERE request_key='draft-convert' AND expected=20)
    THEN RAISE EXCEPTION 'Draft pricing, conversion or rollback mismatch'; END IF;
    RAISE NOTICE 'Verified 3 orders, 2 checkout receipts, 1 draft conversion, 6 audit events and inventory across 2 tenants';
END $$;

DO $$
BEGIN
    IF (SELECT count(*) FROM critical.commands c JOIN critical.journal j USING(command_id)
        JOIN critical.responses r ON (r.tenant,r.subject,r.operation,r.request_key)=
            (c.tenant,c.subject,c.operation,c.request_key) WHERE c.request_key='race-cart') <> 1
    THEN RAISE EXCEPTION 'Racing cart commands did not commit one receipt, journal and snapshot'; END IF;
    IF (SELECT last_value FROM market.retry_attempts) <> 2
        OR (SELECT last_value FROM market.retry_exhausted) <> 4
        OR EXISTS (SELECT FROM critical.commands WHERE request_key='retry-exhausted')
        OR (SELECT count(*) FROM critical.responses r JOIN market.carts c
            ON c.tenant=r.tenant AND c.subject=r.subject AND c.id=r.body::jsonb#>>'{cart,id}'
            WHERE r.request_key='cart-retry' AND r.resource='/store/carts') <> 1
        OR has_table_privilege('shop','critical.responses','UPDATE,DELETE,TRUNCATE')
    THEN RAISE EXCEPTION 'Retry budget, rollback, or response evidence mismatch'; END IF;
END $$;

DO $$
BEGIN
    IF EXISTS (SELECT FROM critical.commands c WHERE c.operation='checkout'
        AND NOT EXISTS (SELECT FROM critical.evidence e WHERE e.command_id=c.command_id
            AND e.tenant=c.tenant AND e.actor=c.subject AND e.field='completed'
            AND e.before_value='false' AND e.after_value='true' AND e.reason='checkout'))
    THEN RAISE EXCEPTION 'Missing checkout audit change'; END IF;
END $$;
