CREATE SCHEMA critical;
CREATE TABLE critical.commands (
    tenant text NOT NULL, subject text NOT NULL, operation text NOT NULL,
    request_key text NOT NULL, resource text NOT NULL, expected bigint NOT NULL,
    semantic bytea NOT NULL, recorded_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant,subject,operation,request_key)
);
INSERT INTO critical.commands(tenant,subject,operation,request_key,resource,expected,semantic)
SELECT tenant,subject,'checkout',request_key,cart_id,expected,sha256(''::bytea) FROM market.receipts;
ALTER TABLE market.receipts RENAME TO legacy_receipts;
CREATE VIEW market.receipts AS SELECT tenant,subject,request_key,resource AS cart_id,expected
FROM critical.commands WHERE operation='checkout';
CREATE TABLE critical.journal (
    seq bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant text NOT NULL, subject text NOT NULL, operation text NOT NULL, resource text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
