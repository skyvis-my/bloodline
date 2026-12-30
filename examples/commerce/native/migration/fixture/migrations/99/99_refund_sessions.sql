ALTER TABLE market.refunds ADD COLUMN session_id text,
    ADD FOREIGN KEY (tenant,session_id) REFERENCES market.payment_captures(tenant,session_id);
