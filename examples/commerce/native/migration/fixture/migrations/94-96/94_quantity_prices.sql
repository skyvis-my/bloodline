CREATE TABLE market.quantity_prices (
    tenant text NOT NULL,
    variant_id text NOT NULL,
    list_id text,
    region_id text,
    minimum integer NOT NULL,
    maximum integer,
    amount bigint NOT NULL CHECK (amount BETWEEN 0 AND 100000000),
    CHECK (minimum>0 AND (maximum IS NULL OR maximum>=minimum)),
    UNIQUE NULLS NOT DISTINCT (tenant,variant_id,list_id,region_id,minimum),
    FOREIGN KEY(tenant,variant_id) REFERENCES market.variants(tenant,id) ON DELETE CASCADE,
    FOREIGN KEY(tenant,list_id) REFERENCES market.pricelists(tenant,id) ON DELETE CASCADE,
    FOREIGN KEY(tenant,region_id) REFERENCES market.regions(tenant,id)
);
CREATE INDEX variant_price_list ON market.quantity_prices(tenant,list_id) WHERE list_id IS NOT NULL;
CREATE TABLE market.tax_preferences (
    tenant text NOT NULL,
    id text NOT NULL DEFAULT 'pref_'||replace(gen_random_uuid()::text,'-',''),
    attribute text NOT NULL CHECK (attribute IN ('currency_code','region_id')),
    value text NOT NULL,
    is_tax_inclusive boolean NOT NULL,
    PRIMARY KEY(tenant,id),
    UNIQUE(tenant,attribute,value)
);

CREATE FUNCTION market.put_tier(t text, vid text, list_key text, data jsonb) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE
    area text := data#>>'{rules,region_id}';
    lo integer;
    hi integer;
    cents numeric;
BEGIN
    IF (jsonb_typeof(data)='object' AND data-ARRAY['amount','currency_code','min_quantity','max_quantity','rules']='{}'
        AND data->>'currency_code'='usd' AND jsonb_typeof(data->'amount')='number'
        AND (NOT data ? 'rules' OR (jsonb_typeof(data->'rules')='object' AND (data->'rules')-'region_id'='{}'
             AND jsonb_typeof(data#>'{rules,region_id}')='string'))
        AND (NOT data ? 'min_quantity' OR (jsonb_typeof(data->'min_quantity')='number'
             AND data->>'min_quantity' ~ '^[1-9][0-9]{0,8}$'))
        AND (NOT data ? 'max_quantity' OR (jsonb_typeof(data->'max_quantity')='number'
             AND data->>'max_quantity' ~ '^[1-9][0-9]{0,8}$'))) IS NOT TRUE THEN RETURN false; END IF;
    cents := (data->>'amount')::numeric*100;
    lo := coalesce((data->>'min_quantity')::integer,1);
    hi := (data->>'max_quantity')::integer;
    IF cents<>trunc(cents) OR cents NOT BETWEEN 0 AND 100000000 OR hi<lo THEN RETURN false; END IF;
    IF EXISTS (SELECT FROM market.quantity_prices p WHERE p.tenant=t AND p.variant_id=vid
        AND p.list_id IS NOT DISTINCT FROM list_key AND p.region_id IS NOT DISTINCT FROM area
        AND int4range(p.minimum,p.maximum,'[]') && int4range(lo,hi,'[]')) THEN RETURN false; END IF;
    INSERT INTO market.quantity_prices VALUES(t,vid,list_key,area,lo,hi,cents);
    RETURN true;
END $$;

ALTER TABLE market.pricelists ADD COLUMN eligible_groups text[],
    ADD COLUMN starts_at timestamptz, ADD COLUMN ends_at timestamptz,
    ADD CHECK (starts_at < ends_at);

CREATE FUNCTION market.sale_list(t text, data jsonb) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    list_key text := 'pl_'||replace(gen_random_uuid()::text,'-','');
    entry jsonb;
    audience text[];
BEGIN
    IF data ? 'rules' THEN
        IF (jsonb_typeof(data->'rules')='object' AND (data->'rules')-'customer.groups.id'='{}'
            AND jsonb_typeof(data#>'{rules,customer.groups.id}')='array') IS NOT TRUE
            THEN RETURN 'invalid'; END IF;
        SELECT array_agg(g.id) INTO audience FROM market.groups g
        WHERE g.tenant=t AND (data#>'{rules,customer.groups.id}') ? g.id;
        IF coalesce(cardinality(audience),0)=0 OR cardinality(audience)<>jsonb_array_length(data#>'{rules,customer.groups.id}')
            THEN RETURN 'invalid'; END IF;
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(data) WHERE key IN ('starts_at','ends_at') AND value <> 'null'
        AND (jsonb_typeof(value)<>'string' OR value#>>'{}' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T.*(Z|[+-][0-9]{2}:[0-9]{2})$'))
        THEN RETURN 'invalid'; END IF;
    IF (data-ARRAY['rules','starts_at','ends_at','title','description','type','status','prices']='{}'
        AND data->>'type'='sale' AND data->>'status' IN ('active','draft')
        AND jsonb_typeof(data->'title')='string'
        AND (NOT data ? 'description' OR jsonb_typeof(data->'description')='string')
        AND jsonb_typeof(data->'prices')='array' AND jsonb_array_length(data->'prices') BETWEEN 1 AND 100)
        IS NOT TRUE THEN RETURN 'invalid'; END IF;
    INSERT INTO market.pricelists(tenant,id,name,currency,description,status,eligible_groups,starts_at,ends_at)
    VALUES(t,list_key,data->>'title','usd',coalesce(data->>'description',''),
           CASE WHEN data->>'status'='active' THEN 'active' ELSE 'inactive' END,audience,
           (data->>'starts_at')::timestamptz,(data->>'ends_at')::timestamptz);
    FOR entry IN SELECT value FROM jsonb_array_elements(data->'prices') LOOP
        IF jsonb_typeof(entry->'variant_id') IS DISTINCT FROM 'string'
            OR NOT market.put_tier(t,entry->>'variant_id',list_key,entry-'variant_id')
            THEN RAISE EXCEPTION 'price list % rejected', list_key USING ERRCODE='22000'; END IF;
    END LOOP;
    RETURN list_key;
EXCEPTION WHEN foreign_key_violation THEN RETURN 'missing';
          WHEN data_exception OR check_violation THEN RETURN 'invalid';
END $$;

CREATE FUNCTION market.resolve_price(t text, vid text, area text, qty bigint, fallback bigint, shopper text DEFAULT NULL)
RETURNS TABLE (amount bigint, compare_at bigint, inclusive boolean) LANGUAGE sql STABLE AS $$
    WITH matches AS (
        SELECT p.* FROM market.quantity_prices p WHERE p.tenant=t AND p.variant_id=vid
        AND (p.region_id IS NULL OR p.region_id=area)
        AND p.minimum<=qty AND (p.maximum IS NULL OR p.maximum>=qty)
    ), normal AS (
        SELECT * FROM matches WHERE list_id IS NULL ORDER BY region_id NULLS LAST LIMIT 1
    ), sale AS (
        SELECT p.* FROM matches p JOIN market.pricelists l ON l.tenant=t AND l.id=p.list_id
        WHERE l.status='active'
          AND (l.starts_at IS NULL OR l.starts_at<=statement_timestamp())
          AND (l.ends_at IS NULL OR l.ends_at>statement_timestamp())
          AND (l.eligible_groups IS NULL OR EXISTS (
              SELECT FROM market.group_members m WHERE m.tenant=t AND m.subject=shopper
                AND m.group_id=ANY(l.eligible_groups)))
        ORDER BY p.amount,p.region_id NULLS LAST,p.list_id LIMIT 1
    ), base AS (
        SELECT n.region_id,coalesce(n.amount,fallback) AS original
        FROM (VALUES (1)) x(v) LEFT JOIN normal n ON true
    ), choice AS (
        SELECT b.original, CASE WHEN s.amount<b.original THEN s.amount ELSE b.original END AS price,
            CASE WHEN s.amount<b.original THEN s.region_id ELSE b.region_id END AS region_id
        FROM base b LEFT JOIN sale s ON true
    )
    SELECT c.price,CASE WHEN c.price<c.original THEN c.original END,
        coalesce((SELECT pref.is_tax_inclusive FROM market.tax_preferences pref WHERE pref.tenant=t
            AND ((c.region_id IS NULL AND pref.attribute='currency_code' AND pref.value='usd')
              OR (pref.attribute='region_id' AND pref.value=c.region_id))),false)
    FROM choice c
$$;

CREATE VIEW market.preference_docs AS
SELECT tenant,id,to_jsonb(p)-'tenant' AS document FROM market.price_preferences p
UNION ALL
SELECT tenant,id,to_jsonb(p)-'tenant' AS document FROM market.tax_preferences p;

CREATE FUNCTION market.sale_document(t text, list_key text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('id',l.id,'title',l.name,'description',l.description,
        'type','sale','status',CASE WHEN l.status='active' THEN 'active' ELSE 'draft' END,
        'starts_at',l.starts_at,'ends_at',l.ends_at,
        'rules',CASE WHEN l.eligible_groups IS NULL THEN '{}'::jsonb
            ELSE jsonb_build_object('customer.groups.id',l.eligible_groups) END,
        'prices',jsonb_agg(jsonb_build_object('variant_id',p.variant_id,'currency_code','usd',
            'amount',p.amount/100.0,'min_quantity',p.minimum,'max_quantity',p.maximum)
            ORDER BY p.variant_id,p.minimum))
    FROM market.pricelists l JOIN market.quantity_prices p ON p.tenant=l.tenant AND p.list_id=l.id
    WHERE l.tenant=t AND l.id=list_key GROUP BY l.tenant,l.id
$$;
