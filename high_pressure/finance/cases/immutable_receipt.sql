DO $$
BEGIN
    INSERT INTO receipts (tenant, actor, request_id, instruction)
    VALUES ('t', 'maker', 'req', 'i');

    BEGIN
        UPDATE receipts SET request_id = 'other'
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'req';
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Receipt update was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'receipts are immutable' THEN RAISE; END IF;
    END;

    BEGIN
        DELETE FROM receipts
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'req';
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Receipt delete was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'receipts are immutable' THEN RAISE; END IF;
    END;

    BEGIN
        TRUNCATE receipts;
        RAISE EXCEPTION SQLSTATE 'P0004' USING MESSAGE = 'Receipt truncate was not blocked';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM IS DISTINCT FROM 'receipts are immutable' THEN RAISE; END IF;
    END;

    IF (SELECT instruction FROM receipts
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'req') IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Original receipt was not preserved';
    END IF;
END $$;
