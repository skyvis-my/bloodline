CREATE TABLE IF NOT EXISTS banking.transfers (
    transfer_key text PRIMARY KEY,
    source text,
    target text,
    amount bigint,
    reverses text UNIQUE REFERENCES banking.transfers (transfer_key),
    CHECK (
        (reverses IS NULL AND source IS NOT NULL AND target IS NOT NULL
            AND source <> target AND amount IS NOT NULL AND amount > 0)
        OR
        (reverses IS NOT NULL AND source IS NULL AND target IS NULL AND amount IS NULL)
    )
);

CREATE OR REPLACE FUNCTION banking.transfer_action(
    op text, k text, src text, dst text, qty bigint, ref text
)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    original banking.transfers%ROWTYPE;
BEGIN
    -- The caller serializes banking writes, including changes to reservations.
    IF op = 'transfer' AND ref IS NULL THEN
        PERFORM ledger.post('demo', k, 'MYR', src, dst, qty);
        INSERT INTO banking.transfers (transfer_key, source, target, amount)
        VALUES (k, src, dst, qty);
    ELSIF op = 'reverse' AND ref IS NOT NULL AND src IS NULL AND dst IS NULL AND qty IS NULL THEN
        SELECT t.* INTO original FROM banking.transfers t WHERE t.transfer_key = ref;
        IF NOT FOUND THEN
            RETURN 'missing';
        END IF;
        IF original.reverses IS NOT NULL OR EXISTS (
            SELECT 1 FROM banking.transfers t WHERE t.reverses = ref
        ) THEN
            RETURN 'conflict';
        END IF;

        IF (ledger.balance('demo', 'MYR', original.target)::numeric
            - banking.reserved(original.target) >= original.amount) IS NOT TRUE THEN
            RETURN 'funds';
        END IF;

        PERFORM ledger.reverse('demo', k, ref);
        INSERT INTO banking.transfers (transfer_key, reverses) VALUES (k, ref);
    ELSE
        RETURN 'conflict';
    END IF;

    RETURN 'ok';
EXCEPTION WHEN unique_violation THEN
    RETURN 'conflict';
END;
$$;
