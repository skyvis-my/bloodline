DO $$
BEGIN
    IF hp.approve('t','i',' ') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'empty approval identity accepted';
    END IF;
    PERFORM hp.approve('t','i','checker');
    IF hp.post('t','i','maker',' ') IS DISTINCT FROM 'denied' OR EXISTS (SELECT FROM receipts) THEN
        RAISE EXCEPTION 'empty key accepted';
    END IF;
END $$;
