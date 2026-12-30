-- PL/pgSQL resolves a CASE branch only when executed. Fail on missing handlers
-- or inaccessible functions even when the current fixtures skip that branch.
DO $$
DECLARE
    binding text[];
    api regprocedure;
    seen integer[] := '{}';
BEGIN
    FOR binding IN SELECT regexp_matches(prosrc, 'WHEN ([0-9]+) THEN result := shop\.(api_[a-z0-9_]+)\(', 'g')
        FROM pg_proc WHERE oid='shop.admin_request(text,text,integer,text,text,text,text,text,text,text)'::regprocedure
    LOOP
        api := to_regprocedure('shop.' || binding[2] || '(text,text,text,text,text,jsonb)');
        IF api IS NULL OR NOT has_function_privilege('shop', api, 'EXECUTE') OR binding[1]::int=ANY(seen) THEN
            RAISE EXCEPTION 'Missing, inaccessible or duplicated route %', binding;
        END IF;
        seen := array_append(seen, binding[1]::int);
    END LOOP;
    IF cardinality(seen) <> 438 THEN RAISE EXCEPTION 'Unexpected admin operation count %', cardinality(seen); END IF;
END $$;
