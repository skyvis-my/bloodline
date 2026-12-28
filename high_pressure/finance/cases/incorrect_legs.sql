DO $$
DECLARE
    checking boolean := false;
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Initial approval failed';
    END IF;

    BEGIN
        UPDATE instructions SET posted = true WHERE tenant = 't' AND id = 'i';
        INSERT INTO journal (tenant, instruction, account, delta) VALUES
            ('t', 'i', 'a', -399),
            ('t', 'i', 'b', 399);

        checking := true;
        SET CONSTRAINTS journal_check_insert, journal_check_posting IMMEDIATE;
        RAISE EXCEPTION 'Balanced legs of 399 accepted for instruction of 400';
    EXCEPTION WHEN SQLSTATE '23514' THEN
        IF NOT checking THEN
            RAISE;
        END IF;
    END;
END $$;
