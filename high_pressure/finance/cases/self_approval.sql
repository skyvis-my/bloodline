DO $$
BEGIN
    IF approve('t', 'i', 'maker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Maker self-approval must be denied';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM instructions
        WHERE tenant = 't' AND id = 'i' AND approved_by IS NULL AND posted IS FALSE
    ) THEN
        RAISE EXCEPTION 'Denied self-approval must leave the instruction pending';
    END IF;

    IF EXISTS (SELECT 1 FROM audit WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'Denied self-approval must not create an audit event';
    END IF;
END $$;
