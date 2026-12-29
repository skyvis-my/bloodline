SET LOCAL ROLE controls_api;
DO $$
BEGIN
    IF controls.propose('t','m','one','src','dest',1,100,'USD') IS NOT TRUE THEN
        RAISE EXCEPTION 'Proposal failed';
    END IF;
    IF controls.propose('t','m','one','src','other',1,100,'USD') IS NOT FALSE THEN
        RAISE EXCEPTION 'Duplicate proposal replaced the intent';
    END IF;
    IF controls.consume('t','m','one','src','dest',1,100,'USD') IS NOT FALSE THEN
        RAISE EXCEPTION 'Missing approval allowed a posting';
    END IF;
    IF controls.approve('t','c','one') IS NOT TRUE THEN
        RAISE EXCEPTION 'Initial approval failed';
    END IF;
    IF controls.approve('t','c','one') IS NOT FALSE THEN
        RAISE EXCEPTION 'Duplicate approval accepted';
    END IF;
    BEGIN
        IF controls.consume('t','m','one','src','dest',1,100,'USD') IS NOT TRUE THEN
            RAISE EXCEPTION 'Expected approval before simulated posting failure';
        END IF;
        RAISE SQLSTATE 'P0004' USING MESSAGE = 'Simulated posting failure';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL;
    END;
END $$;
RESET ROLE;
DO $$
BEGIN
    IF EXISTS (SELECT FROM controls.spending) OR EXISTS (SELECT FROM controls.requests WHERE consumed)
       OR EXISTS (SELECT FROM controls.audit WHERE event='consumed') THEN
        RAISE EXCEPTION 'Aborted posting left committed state';
    END IF;
    IF controls.consume('t','m','one','src','dest',1,100,'USD') IS NOT TRUE THEN
        RAISE EXCEPTION 'Retry failed';
    END IF;
    IF controls.consume('t','m','one','src','dest',1,100,'USD') IS NOT FALSE THEN
        RAISE EXCEPTION 'Duplicate consumption accepted';
    END IF;
    IF (SELECT spent FROM controls.spending) IS DISTINCT FROM 100
       OR (SELECT array_agg(event || '/' || actor ORDER BY event) FROM controls.audit)
          IS DISTINCT FROM ARRAY['approved/c','consumed/m','proposed/m'] THEN
        RAISE EXCEPTION 'Retry did not leave one debit and three audit events';
    END IF;
END $$;
