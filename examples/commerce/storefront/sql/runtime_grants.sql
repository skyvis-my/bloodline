GRANT EXECUTE ON FUNCTION market.order_edit(text,text,text,text,jsonb,bigint,bigint,text) TO shop;
GRANT SELECT, UPDATE ON market.current_sessions TO shop;
GRANT SELECT ON market.country_catalog, market.admin_regions, market.currency_catalog, market.net_captures, market.session_reversals TO shop;
GRANT SELECT ON market.event_subscribers, market.receipts, critical.command_history TO shop;
GRANT SELECT, INSERT ON market.payment_captures, market.credit_activities TO shop;
GRANT SELECT, INSERT ON critical.commands, critical.responses TO shop;
GRANT INSERT ON critical.journal, critical.evidence TO shop;
GRANT USAGE ON SCHEMA critical, market TO shop;
GRANT SELECT, INSERT ON market.products, market.carts, market.lines, market.orders, market.outbox TO shop;
GRANT SELECT, INSERT ON market.audit TO shop;
GRANT USAGE ON SEQUENCE market.outbox_seq_seq TO shop;
GRANT UPDATE(stock,title,unit_price,metadata,channel_scoped), DELETE ON market.products TO shop;
GRANT SELECT ON market.product_options TO shop;
GRANT SELECT ON market.preference_docs, market.line_prices, market.effective_channels, market.reservation_documents, market.cart_priced_lines, market.store_carts, market.store_regions, market.pending_orders, market.store_categories, market.store_taxonomy, market.store_products TO shop;
GRANT UPDATE(price_snapshot, sales_channel_id, customer_subject, version, completed, quote, details, email, shipping_address) ON market.carts TO shop;
GRANT UPDATE(quantity), DELETE ON market.lines TO shop;
GRANT UPDATE(payment,status, subject, items, quote,details,email,locale,metadata,shipping_address,billing_address,archived_at,completed_at,updated_at) ON market.orders TO shop;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA market TO shop;
GRANT SELECT, INSERT ON market.compensation_effects, market.compensations TO shop;
GRANT UPDATE(state,attempts,last_error,version) ON market.compensations TO shop;
SELECT format('GRANT SELECT, INSERT, UPDATE, DELETE ON market.%I TO shop', tablename)
FROM pg_tables WHERE schemaname='market' AND tablename NOT IN ('country_catalog','currency_catalog','session_reversals','event_subscribers','workflow_step_effects','compensations','compensation_effects','products','carts','lines','orders','legacy_receipts','payment_captures','credit_activities','outbox','audit') \gexec
GRANT EXECUTE ON FUNCTION market.audit_log_record(market.audit_logs),
    market.audit_log_document(market.audit_logs,jsonb,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION market.sale_stamp(timestamp with time zone) TO shop;
GRANT EXECUTE ON FUNCTION market.price_set_id(text, text) TO shop;
GRANT EXECUTE ON FUNCTION market.sale_price_key(market.quantity_prices) TO shop;
GRANT EXECUTE ON FUNCTION market.sale_price_record(market.quantity_prices, jsonb) TO shop;
GRANT EXECUTE ON FUNCTION market.sale_prices(text, text, jsonb) TO shop;
GRANT EXECUTE ON FUNCTION market.sale_list_document(market.pricelists, jsonb, jsonb) TO shop;
GRANT EXECUTE ON FUNCTION market.sale_instant(text) TO shop;
GRANT EXECUTE ON FUNCTION market.admin_sale_list(text, jsonb) TO shop;
