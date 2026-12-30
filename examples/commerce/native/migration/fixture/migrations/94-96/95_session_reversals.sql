ALTER TABLE market.payment_sessions
    DROP CONSTRAINT payment_sessions_tenant_collection_id_key,
    ADD COLUMN retired_at timestamptz;
CREATE UNIQUE INDEX current_session_per_collection ON market.payment_sessions(tenant,collection_id)
    WHERE retired_at IS NULL;
CREATE VIEW market.current_sessions AS
    SELECT * FROM market.payment_sessions WHERE retired_at IS NULL;

CREATE TABLE market.session_reversals (
    tenant text NOT NULL,
    receipt text NOT NULL CHECK (length(btrim(receipt)) BETWEEN 1 AND 150),
    session_id text NOT NULL,
    kind text NOT NULL CHECK (kind IN ('cancel','refund')),
    amount bigint NOT NULL CHECK ((kind='cancel' AND amount=0) OR (kind='refund' AND amount>0)),
    currency text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant,receipt),
    FOREIGN KEY (tenant,session_id) REFERENCES market.payment_sessions(tenant,id)
);
CREATE INDEX reversals_by_session ON market.session_reversals(tenant,session_id);

CREATE VIEW market.net_captures AS
    SELECT k.tenant,k.id,k.session_id,k.collection_id,k.amount-r.refunded AS amount,k.currency,k.created_at
    FROM market.payment_captures k
    JOIN market.current_sessions s ON s.tenant=k.tenant AND s.id=k.session_id
    CROSS JOIN LATERAL (
        SELECT coalesce(sum(amount),0)::bigint refunded FROM market.session_reversals
        WHERE tenant=k.tenant AND session_id=k.session_id AND kind='refund'
    ) r;

CREATE FUNCTION market.reverse_cart_payment(scope text, session_key text, event_key text,
    action text, major_amount numeric) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    prior market.session_reversals%ROWTYPE;
    unit text;
    captured bigint;
    refunded bigint;
    minor bigint;
    closed boolean;
BEGIN
    IF major_amount IS NULL OR major_amount*100 <> trunc(major_amount*100) THEN
        RAISE EXCEPTION 'Invalid amount precision';
    END IF;
    minor := major_amount*100;
    SELECT p.currency,c.completed OR s.retired_at IS NOT NULL OR c.version<>p.version INTO unit,closed
    FROM market.payment_sessions s
    JOIN market.payment_collections p ON p.tenant=s.tenant AND p.id=s.collection_id
    JOIN market.carts c ON c.tenant=p.tenant AND c.id=p.cart_id
    WHERE s.tenant=scope AND s.id=session_key AND s.provider='pp_system_default' AND s.status='authorized'
    FOR UPDATE OF c,p,s;
    IF NOT FOUND THEN RAISE EXCEPTION 'Unknown authorized payment'; END IF;
    SELECT * INTO prior FROM market.session_reversals WHERE tenant=scope AND receipt=event_key;
    IF FOUND THEN
        IF (prior.session_id,prior.kind,prior.amount) IS DISTINCT FROM (session_key,action,minor)
            THEN RAISE EXCEPTION 'Receipt conflict'; END IF;
        RETURN prior.receipt;
    END IF;
    IF closed THEN RAISE EXCEPTION 'Inactive cart payment'; END IF;
    SELECT amount INTO captured FROM market.payment_captures WHERE tenant=scope AND session_id=session_key;
    SELECT coalesce(sum(amount),0) INTO refunded FROM market.session_reversals
        WHERE tenant=scope AND session_id=session_key;
    IF (action='cancel' AND captured IS NOT NULL)
        OR (action='refund' AND (captured IS NULL OR minor>captured-refunded)) THEN
        RAISE EXCEPTION 'Reversal exceeds available balance';
    END IF;
    INSERT INTO market.session_reversals(tenant,receipt,session_id,kind,amount,currency)
        VALUES(scope,event_key,session_key,action,minor,unit);
    IF action='cancel' OR minor=captured-refunded THEN
        UPDATE market.payment_sessions SET retired_at=now() WHERE tenant=scope AND id=session_key;
    END IF;
    RETURN event_key;
END
$$;
REVOKE EXECUTE ON FUNCTION market.reverse_cart_payment(text,text,text,text,numeric) FROM PUBLIC;
