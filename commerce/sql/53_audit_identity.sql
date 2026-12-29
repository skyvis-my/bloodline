ALTER TABLE market.audit ADD COLUMN id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY;
CREATE INDEX market_audit_recent ON market.audit (tenant, id DESC);
