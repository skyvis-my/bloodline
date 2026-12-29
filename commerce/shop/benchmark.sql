DO $$
BEGIN
    IF EXISTS (SELECT FROM critical.commands c LEFT JOIN critical.journal j
        USING (command_id,tenant,subject,operation,resource) WHERE j.seq IS NULL)
    THEN RAISE EXCEPTION 'Missing or mismatched command journal'; END IF;
    IF has_table_privilege('shop','market.credit_activities','UPDATE,DELETE,TRUNCATE')
       OR has_table_privilege('shop','critical.commands','UPDATE,DELETE,TRUNCATE')
       OR has_table_privilege('shop','critical.journal','UPDATE,DELETE,TRUNCATE')
    THEN RAISE EXCEPTION 'Mutable command or credit evidence'; END IF;
    IF (SELECT count(*) FROM critical.commands) <> 231 OR (SELECT count(*) FROM critical.journal) <> 231 THEN
        RAISE EXCEPTION 'Critical evidence mismatch';
    END IF;
    IF (SELECT count(*) FROM market.orders WHERE details->>'email'='guest@example.test'
        AND quote->>'total'='1200' AND payment='pending') <> 33
        OR (SELECT count(*) FROM market.payment_sessions WHERE status='pending' AND provider='offline') <> 33
        OR (SELECT count(*) FROM market.receipts) <> 33
        OR (SELECT count(*) FROM market.audit) <> 33
        OR (SELECT count(*) FROM market.outbox) <> 33
        OR (SELECT stock FROM market.products WHERE tenant='demo' AND id='tea') IS DISTINCT FROM 67
    THEN RAISE EXCEPTION 'Market checkout evidence mismatch'; END IF;
    RAISE NOTICE 'Market verified 33 orders, receipts, audit entries, events and units sold';
END $$;
