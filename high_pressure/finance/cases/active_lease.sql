DO $$
BEGIN
    INSERT INTO outbox (tenant, instruction) VALUES ('t', 'i');

    IF (SELECT (tenant, instruction) FROM claim('first', 60))
        IS DISTINCT FROM ('t'::text, 'i'::text) THEN
        RAISE EXCEPTION 'First claim did not return the due item';
    END IF;
    IF EXISTS (SELECT FROM claim('second', 60)) THEN
        RAISE EXCEPTION 'Active lease allowed a second claim';
    END IF;
    IF finish('t', 'i', 'first') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Original lease could not finish delivery';
    END IF;

    UPDATE outbox SET available_at = now() - interval '1 day'
    WHERE tenant = 't' AND instruction = 'i';
    IF EXISTS (SELECT FROM claim('third', 60)) THEN
        RAISE EXCEPTION 'Completed item was redelivered';
    END IF;
    IF NOT EXISTS (SELECT FROM outbox WHERE tenant = 't' AND instruction = 'i'
                   AND delivered_at IS NOT NULL AND attempts = 1) THEN
        RAISE EXCEPTION 'Expected one completed delivery with exactly one attempt';
    END IF;
END $$;
