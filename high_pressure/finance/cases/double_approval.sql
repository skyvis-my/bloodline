DO $$
DECLARE
    rejected boolean;
    replacement text;
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Initial approval failed';
    END IF;
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Repeat approval by original approver was not denied';
    END IF;
    IF approve('t', 'i', 'other') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Second approval by another actor was not denied';
    END IF;

    FOREACH replacement IN ARRAY ARRAY['other', NULL]::text[] LOOP
        rejected := false;
        BEGIN
            UPDATE instructions SET approved_by = replacement
            WHERE tenant = 't' AND id = 'i';
        EXCEPTION WHEN OTHERS THEN
            rejected := true;
        END;
        IF NOT rejected THEN
            RAISE EXCEPTION 'Direct change of approver to % was not rejected', replacement;
        END IF;
    END LOOP;

    IF (SELECT approved_by FROM instructions WHERE tenant = 't' AND id = 'i')
        IS DISTINCT FROM 'checker' THEN
        RAISE EXCEPTION 'Original approver was not preserved';
    END IF;
    IF (SELECT array_agg(actor) FROM audit
        WHERE tenant = 't' AND instruction = 'i' AND event = 'approved')
        IS DISTINCT FROM ARRAY['checker']::text[] THEN
        RAISE EXCEPTION 'Expected exactly one approval audit by checker';
    END IF;
END $$;
