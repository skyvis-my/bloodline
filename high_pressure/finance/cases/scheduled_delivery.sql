DO $$
BEGIN
    INSERT INTO outbox (tenant, instruction, available_at)
    VALUES ('t', 'i', clock_timestamp() + interval '1 hour');

    IF EXISTS (SELECT 1 FROM claim('early', 60)) THEN
        RAISE EXCEPTION 'Claim returned an item before available_at';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM outbox WHERE tenant = 't' AND instruction = 'i'
          AND attempts = 0 AND lease_id IS NULL AND lease_until IS NULL
    ) THEN
        RAISE EXCEPTION 'Early claim changed attempts or lease';
    END IF;

    UPDATE outbox SET available_at = clock_timestamp()
    WHERE tenant = 't' AND instruction = 'i';

    IF NOT EXISTS (
        SELECT 1 FROM claim('due', 60) WHERE tenant = 't' AND instruction = 'i'
    ) THEN
        RAISE EXCEPTION 'Claim skipped the item once due';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM outbox WHERE tenant = 't' AND instruction = 'i'
          AND attempts = 1 AND lease_id = 'due' AND lease_until > clock_timestamp()
    ) THEN
        RAISE EXCEPTION 'Due claim did not record its first active lease';
    END IF;
END $$;
