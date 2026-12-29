CREATE SCHEMA IF NOT EXISTS banking;

CREATE TABLE IF NOT EXISTS banking.holds (
    hold_key text PRIMARY KEY,
    source text NOT NULL,
    target text NOT NULL,
    amount bigint NOT NULL CHECK (amount > 0),
    status text NOT NULL CHECK (status IN ('active', 'settled', 'released')),
    CHECK (source <> target)
);

CREATE INDEX IF NOT EXISTS holds_active_source_idx ON banking.holds (source)
WHERE status = 'active';

CREATE OR REPLACE FUNCTION banking.reserved(src text)
RETURNS bigint LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(sum(hold.amount), 0)::bigint
    FROM banking.holds AS hold
    WHERE hold.source = src AND hold.status = 'active';
$$;

-- The caller serializes all banking writes and owns command idempotency.
-- Before a hold, the caller validates the accounts and amount and checks funds
-- against current reservations in the same serialized transaction.
-- Settle and release identify the original hold by ref and use its saved payload.
-- The ledger migration supplies ledger.post. A posting failure leaves the
-- reservation active. A ledger key collision returns 'conflict'.
CREATE OR REPLACE FUNCTION banking.hold_action(
    op text, k text, src text, dst text, qty bigint, ref text
)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    saved_hold banking.holds%ROWTYPE;
BEGIN
    IF op = 'hold' THEN
        -- The private prefix prevents an ordinary approval or transfer from
        -- consuming the authorization reserved for settlement.
        IF NOT controls.propose('demo','maker','hold:' || k,src,dst,1,qty,'MYR') THEN
            RETURN 'denied';
        END IF;
        INSERT INTO banking.holds (hold_key, source, target, amount, status)
        VALUES (k, src, dst, qty, 'active');
        RETURN 'ok';
    END IF;

    IF op IS NULL OR op NOT IN ('settle', 'release') THEN
        RETURN 'conflict';
    END IF;

    SELECT hold.* INTO saved_hold
    FROM banking.holds AS hold
    WHERE hold.hold_key = ref;
    IF NOT FOUND THEN
        RETURN 'missing';
    END IF;
    IF saved_hold.status <> 'active' THEN
        RETURN 'conflict';
    END IF;

    IF op = 'settle' THEN
        IF NOT controls.approve('demo','checker','hold:' || ref) THEN RETURN 'denied'; END IF;
        IF NOT controls.consume('demo','maker','hold:' || ref,saved_hold.source,
                saved_hold.target,1,saved_hold.amount,'MYR') THEN
            -- Roll back approval if today's spending limit has been reached.
            RAISE EXCEPTION 'settlement denied' USING ERRCODE = 'P6002';
        END IF;
        PERFORM ledger.post('demo', k, 'MYR', saved_hold.source, saved_hold.target, saved_hold.amount);
    END IF;

    UPDATE banking.holds AS hold
    SET status = CASE op WHEN 'settle' THEN 'settled' ELSE 'released' END
    WHERE hold.hold_key = ref;
    RETURN 'ok';
EXCEPTION
    WHEN unique_violation THEN RETURN 'conflict';
    WHEN SQLSTATE 'P6002' THEN RETURN 'denied';
END;
$$;

REVOKE EXECUTE ON FUNCTION banking.reserved(text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION banking.hold_action(text, text, text, text, bigint, text) FROM PUBLIC;
