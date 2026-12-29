CREATE UNIQUE INDEX collection_handle ON market.taxonomy(tenant,handle) WHERE kind='collection';
DO $$
DECLARE
    entry record;
    candidate text;
BEGIN
    FOR entry IN SELECT tenant,id,name FROM market.taxonomy
        WHERE kind='collection' AND handle IS NULL ORDER BY tenant,created_at,id
    LOOP
        candidate := lower(regexp_replace(trim(entry.name),'[[:space:]]+','-','g'));
        IF candidate = '' THEN candidate := entry.id; END IF;
        IF EXISTS (SELECT FROM market.taxonomy WHERE tenant=entry.tenant AND kind='collection' AND handle=candidate) THEN
            candidate := entry.id;
            WHILE EXISTS (SELECT FROM market.taxonomy WHERE tenant=entry.tenant AND kind='collection' AND handle=candidate) LOOP
                candidate := candidate || '-';
            END LOOP;
        END IF;
        UPDATE market.taxonomy SET handle=candidate WHERE tenant=entry.tenant AND id=entry.id;
    END LOOP;
END $$;
