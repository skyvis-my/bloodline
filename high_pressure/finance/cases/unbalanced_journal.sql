DO $$
DECLARE
    checking boolean := false;
BEGIN
    BEGIN
        UPDATE instructions SET approved_by = 'checker', posted = true
        WHERE tenant = 't' AND id = 'i';
        INSERT INTO journal (tenant, instruction, account, delta) VALUES
            ('t', 'i', 'a', -400),
            ('t', 'i', 'b', 399);

        checking := true;
        SET CONSTRAINTS ALL IMMEDIATE;
        RAISE EXCEPTION 'Deferred check accepted an unbalanced journal';
    EXCEPTION WHEN SQLSTATE '23514' THEN
        IF checking IS DISTINCT FROM true THEN
            RAISE;
        END IF;
    END;
END $$;
