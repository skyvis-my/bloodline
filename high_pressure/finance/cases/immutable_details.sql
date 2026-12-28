DO $$
DECLARE
    mutation text;
BEGIN
    INSERT INTO accounts (tenant, id, currency)
    VALUES ('t', 'c', 'MYR'), ('other', 'a', 'MYR'), ('other', 'b', 'MYR');

    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected initial approval';
    END IF;

    FOREACH mutation IN ARRAY ARRAY[
        'tenant = ''other''', 'id = ''j''', 'maker = ''another_maker''',
        'src = ''c''', 'dst = ''c''', 'currency = ''USD''', 'amount = 401',
        'approved_by = ''another_checker''', 'approved_by = NULL'
    ] LOOP
        BEGIN
            EXECUTE 'UPDATE instructions SET ' || mutation || ' WHERE tenant = $1 AND id = $2'
                USING 't', 'i';
            RAISE EXCEPTION 'Approved instruction allowed change: %', mutation;
        EXCEPTION WHEN SQLSTATE '23514' THEN
            NULL;
        END;
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM instructions
                   WHERE tenant = 't' AND id = 'i' AND maker = 'maker'
                     AND src = 'a' AND dst = 'b' AND currency = 'MYR' AND amount = 400
                     AND approved_by = 'checker' AND posted IS FALSE) THEN
        RAISE EXCEPTION 'Approved instruction did not retain its original details and approver';
    END IF;
END $$;
