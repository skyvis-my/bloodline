DO $$
BEGIN
    IF (SELECT count(*) FROM market.payment_captures) <> 1
       OR (SELECT sum(amount) FROM market.refunds) IS DISTINCT FROM 2000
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
    IF has_table_privilege('shop','market.payment_captures','UPDATE,DELETE,TRUNCATE')
       OR NOT has_table_privilege('shop','market.payment_captures','SELECT')
       OR NOT has_table_privilege('shop','market.payment_captures','INSERT')
    THEN RAISE EXCEPTION 'Capture evidence must be append-only for shop'; END IF;
    IF (SELECT count(*) FROM critical.commands WHERE request_key='stock-test') <> 1
       OR (SELECT count(*) FROM critical.journal WHERE resource='/admin/products/mint/stock') <> 2
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='mint') IS DISTINCT FROM 9
       OR (SELECT count(*) FROM critical.commands WHERE operation='checkout') <> 2
    THEN RAISE EXCEPTION 'Critical mutation replay or rollback mismatch'; END IF;
    IF (SELECT count(*) FROM market.orders) <> 2
       OR (SELECT count(*) FROM market.receipts) <> 2
       OR (SELECT count(*) FROM market.carts WHERE completed) <> 2
       OR (SELECT count(*) FROM market.audit) <> 5
       OR (SELECT count(*) FROM market.outbox) <> 5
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
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='tea') IS DISTINCT FROM 98
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='mug') IS DISTINCT FROM 1
       OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='mint') IS DISTINCT FROM 9
       OR (SELECT stock FROM market.products WHERE tenant='second' AND id='tea') IS DISTINCT FROM 5
    THEN RAISE EXCEPTION 'Price, lifecycle or inventory mismatch'; END IF;
    RAISE NOTICE 'Verified 2 orders, 2 receipts, 5 audit events and inventory across 2 tenants';
END $$;
