DO $$
BEGIN
    INSERT INTO audit (tenant, instruction, actor, event)
    VALUES ('t', 'i', 'checker', 'approved');

    BEGIN
        UPDATE audit SET actor = 'other'
        WHERE tenant = 't' AND instruction = 'i' AND event = 'approved';
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Audit update was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'audit is append-only' THEN RAISE; END IF;
    END;

    BEGIN
        DELETE FROM audit
        WHERE tenant = 't' AND instruction = 'i' AND event = 'approved';
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Audit delete was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'audit is append-only' THEN RAISE; END IF;
    END;

    IF (SELECT actor FROM audit WHERE tenant = 't' AND instruction = 'i' AND event = 'approved')
        IS DISTINCT FROM 'checker' THEN
        RAISE EXCEPTION 'Original audit record was not preserved';
    END IF;
END $$;
