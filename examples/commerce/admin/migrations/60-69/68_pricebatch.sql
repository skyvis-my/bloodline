
SET search_path = market, pg_catalog;

ALTER TABLE market.pricelists
    ADD COLUMN description text NOT NULL DEFAULT '',
    ADD COLUMN status text NOT NULL DEFAULT 'active',
    ADD COLUMN metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN updated_at timestamp with time zone,
    ADD CHECK (length(description) <= 512),
    ADD CHECK (status IN ('active', 'inactive')),
    ADD CHECK (jsonb_typeof(metadata) = 'object');

CREATE FUNCTION market.price_list_doc(t text, list_id text)
RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT json_build_object('pricelist', json_build_object(
        'id', l.id, 'name', l.name, 'currency', l.currency,
        'description', l.description, 'status', l.status, 'metadata', l.metadata,
        'created_at', l.created_at, 'updated_at', l.updated_at,
        'prices', COALESCE((SELECT json_agg(json_build_object('product_id', p.product_id, 'price', p.price)
                                         ORDER BY p.product_id)
                            FROM market.prices p
                            WHERE p.tenant = l.tenant AND p.pricelist_id = l.id), '[]'::json)))
    FROM market.pricelists l WHERE l.tenant = t AND l.id = list_id
$$;

CREATE FUNCTION market.price_batch(t text, list_id text, data jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    live text;
    entries integer;
    singles integer;
    priced integer;
    total integer;
BEGIN
    IF jsonb_typeof(data) <> 'object' OR data - ARRAY['create', 'update', 'delete'] <> '{}'
       OR jsonb_typeof(data->'create') IS DISTINCT FROM 'array'
       OR jsonb_typeof(data->'update') IS DISTINCT FROM 'array'
       OR jsonb_typeof(data->'delete') IS DISTINCT FROM 'array'
    THEN RETURN 'invalid'; END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(data->'create') AS e(entry)
               WHERE jsonb_typeof(e.entry) <> 'object')
       OR EXISTS (SELECT FROM jsonb_array_elements(data->'update') AS u(entry)
                  WHERE jsonb_typeof(u.entry) <> 'object')
       OR EXISTS (SELECT FROM jsonb_array_elements(data->'delete') AS d(pid)
                  WHERE jsonb_typeof(d.pid) <> 'string')
    THEN RETURN 'invalid'; END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(data->'create') AS e(entry)
               WHERE e.entry - ARRAY['product_id', 'price'] <> '{}'
                  OR COALESCE(e.entry->>'product_id', '') !~ '^[a-z0-9_-]{1,64}$'
                  OR COALESCE(e.entry->>'price', '') !~ '^[0-9]{1,9}$')
       OR EXISTS (SELECT FROM jsonb_array_elements(data->'update') AS u(entry)
                  WHERE u.entry - ARRAY['product_id', 'price'] <> '{}'
                     OR COALESCE(u.entry->>'product_id', '') !~ '^[a-z0-9_-]{1,64}$'
                     OR COALESCE(u.entry->>'price', '') !~ '^[0-9]{1,9}$')
       OR EXISTS (SELECT FROM jsonb_array_elements(data->'delete') AS d(pid)
                  WHERE d.pid #>> '{}' !~ '^[a-z0-9_-]{1,64}$')
    THEN RETURN 'invalid'; END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(data->'create') AS e(entry)
               WHERE (e.entry->>'price')::bigint > 100000000)
       OR EXISTS (SELECT FROM jsonb_array_elements(data->'update') AS u(entry)
                  WHERE (u.entry->>'price')::bigint > 100000000)
    THEN RETURN 'invalid'; END IF;
    SELECT count(*), count(DISTINCT pid) INTO entries, singles FROM (
        SELECT e.entry->>'product_id' AS pid FROM jsonb_array_elements(data->'create') AS e(entry)
        UNION ALL
        SELECT u.entry->>'product_id' FROM jsonb_array_elements(data->'update') AS u(entry)
        UNION ALL
        SELECT d.pid #>> '{}' FROM jsonb_array_elements(data->'delete') AS d(pid)
    ) asked;
    IF entries = 0 OR entries <> singles THEN RETURN 'invalid'; END IF;

    SELECT pricelists.status INTO live FROM market.pricelists
        WHERE tenant = t AND id = list_id FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF live <> 'active' THEN RETURN 'conflict'; END IF;

    SELECT count(*) INTO priced FROM jsonb_array_elements(data->'create') AS e(entry)
        WHERE NOT EXISTS (SELECT 1 FROM market.products p
                          WHERE p.tenant = t AND p.id = e.entry->>'product_id');
    IF priced > 0 THEN RETURN 'missing'; END IF;

    SELECT count(*) INTO priced FROM jsonb_array_elements(data->'create') AS e(entry)
        WHERE EXISTS (SELECT 1 FROM market.prices x
                      WHERE x.tenant = t AND x.pricelist_id = list_id AND x.product_id = e.entry->>'product_id');
    IF priced > 0 THEN RETURN 'conflict'; END IF;

    SELECT count(*) INTO priced FROM jsonb_array_elements(data->'update') AS u(entry)
        WHERE NOT EXISTS (SELECT 1 FROM market.prices x
                          WHERE x.tenant = t AND x.pricelist_id = list_id AND x.product_id = u.entry->>'product_id');
    IF priced > 0 THEN RETURN 'missing'; END IF;

    SELECT count(*) INTO priced FROM jsonb_array_elements(data->'delete') AS d(pid)
        WHERE NOT EXISTS (SELECT 1 FROM market.prices x
                          WHERE x.tenant = t AND x.pricelist_id = list_id AND x.product_id = d.pid #>> '{}');
    IF priced > 0 THEN RETURN 'missing'; END IF;

    SELECT count(*) INTO total FROM market.prices WHERE tenant = t AND pricelist_id = list_id;
    IF total + (SELECT count(*) FROM jsonb_array_elements(data->'create'))
             - (SELECT count(*) FROM jsonb_array_elements(data->'delete')) > 64
    THEN RETURN 'conflict'; END IF;

    DELETE FROM market.prices p USING jsonb_array_elements(data->'delete') AS d(pid)
        WHERE p.tenant = t AND p.pricelist_id = list_id AND p.product_id = d.pid #>> '{}';
    UPDATE market.prices p SET price = (u.entry->>'price')::bigint
        FROM jsonb_array_elements(data->'update') AS u(entry)
        WHERE p.tenant = t AND p.pricelist_id = list_id AND p.product_id = u.entry->>'product_id';
    INSERT INTO market.prices (tenant, pricelist_id, product_id, price)
        SELECT t, list_id, e.entry->>'product_id', (e.entry->>'price')::bigint
        FROM jsonb_array_elements(data->'create') AS e(entry);
    UPDATE market.pricelists SET updated_at = CURRENT_TIMESTAMP WHERE tenant = t AND id = list_id;
    RETURN 'ok';
END $$;
