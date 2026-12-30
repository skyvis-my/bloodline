SET search_path = market, pg_catalog;

-- market.sale_document decided that a row of market.pricelists was an Admin price list by asking
-- whether it had quantity tiers. That answer is not the same fact: a list is a sale list because
-- the price list route filed it, and a sale list is allowed to be created empty and to have every
-- price removed again. An empty body was refused at the door by market.sale_list and a drained list
-- disappeared from the listing, so the type is stored on the row instead of guessed from its children.
ALTER TABLE market.pricelists
    ADD COLUMN price_type text,
    ADD CHECK (price_type IN ('sale', 'overwrite'));

-- Tiers only ever reach a list through the price list routes, so a row that already has them was
-- filed as a sale list by one of them. A list the catalog writer filed holds market.prices rows and
-- stays unmarked: its name, currency and product numbers are a different record with a different read.
UPDATE market.pricelists l SET price_type = 'sale'
    WHERE l.price_type IS NULL
      AND EXISTS (SELECT 1 FROM market.quantity_prices p
                  WHERE p.tenant = l.tenant AND p.list_id = l.id);

-- The listing walks one tenant's Admin lists newest first and never looks at the catalog rows.
CREATE INDEX pricelists_admin_lists ON market.pricelists (tenant, created_at DESC, id)
    WHERE price_type IS NOT NULL;

-- An instant leaves as UTC wall time with milliseconds, which is the spelling the Admin API prints.
-- A missing bound stays missing rather than becoming an epoch, because a sale list with no end date
-- is open ended and a reader has to be able to tell that apart.
CREATE FUNCTION market.sale_stamp(at timestamp with time zone) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN at IS NULL THEN NULL
        ELSE to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    END
$$;

-- The pricing model keeps one price set per variant, so the set follows from the variant instead of
-- needing a table the tier writer would have to maintain beside every price it files.
CREATE FUNCTION market.price_set_id(t text, variant text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT 'pset_' || substr(md5(concat(t, ':', variant)), 1, 26)
$$;

-- A tier row has no key of its own. The parts of its unique key spell it, and that spelling is the
-- one admin.pricebatch addresses a tier by on the batch route, so the read, the batch body and the
-- reply name the same price with the same string. Region stands for itself, "-" for no region.
CREATE FUNCTION market.sale_price_key(p market.quantity_prices) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT 'tp_' || p.variant_id || '.' || coalesce(p.region_id, '-') || '.' || p.minimum::text
$$;

-- Both shapes a price is answered with come from one record: the price list route keeps the price
-- set and the price rules the query graph resolves, and the prices array inside a price list answers
-- with the flattened variant_id and rules map the API transforms them into. Amounts are cents.
-- The tier table records no timestamps, and it cannot gain any without replacing the column-less
-- insert in the shared market.put_tier, so the stamp names answer with null.
CREATE FUNCTION market.sale_price_record(p market.quantity_prices, names jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN jsonb_typeof(names) <> 'array' THEN '{}'::jsonb ELSE COALESCE((
        SELECT jsonb_object_agg(f.key, f.value) FROM jsonb_each(jsonb_build_object(
            'id', market.sale_price_key(p),
            'currency_code', 'usd',
            'amount', round(p.amount / 100.0, 2),
            'min_quantity', p.minimum,
            'max_quantity', p.maximum,
            'created_at', NULL::text,
            'updated_at', NULL::text,
            'deleted_at', NULL::text,
            'variant_id', p.variant_id,
            'rules', CASE WHEN p.region_id IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('region_id', p.region_id)
            END,
            'price_set', jsonb_build_object('id', market.price_set_id(p.tenant, p.variant_id),
                'variant', jsonb_build_object('id', p.variant_id)),
            'price_rules', CASE WHEN p.region_id IS NULL THEN '[]'::jsonb
                ELSE jsonb_build_array(jsonb_build_object('attribute', 'region_id',
                    'value', p.region_id))
            END)) f
        WHERE f.key = 'id' OR f.key IN (SELECT n.v FROM jsonb_array_elements_text(names) n (v))),
        '{}'::jsonb)
    END
$$;

-- Tiers of one list are ordered by the variant they belong to and then by the quantity they start at,
-- with the unregioned price first: the table has no insertion order to read back, and a page that
-- reordered between two reads would repeat or drop a price.
CREATE FUNCTION market.sale_prices(t text, list_key text, names jsonb) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(market.sale_price_record(p, names)
        ORDER BY p.variant_id, p.minimum, p.region_id NULLS FIRST, p.amount), '[]'::jsonb)
    FROM market.quantity_prices p
    WHERE p.tenant = t AND p.list_id = list_key
$$;

-- keys picks the top level names the answer carries and names narrows the prices array, which is
-- only read when it was asked for. A list the catalog writer filed has no Admin shape and answers
-- with nothing, so the handler tells the two records apart before projecting.
CREATE FUNCTION market.sale_list_document(l market.pricelists, keys jsonb, names jsonb)
RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH asked (v) AS (
        SELECT a.v FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(keys) = 'array' THEN keys ELSE '[]'::jsonb END) a (v)
    )
    SELECT CASE WHEN l.price_type IS NULL THEN '{}'::jsonb ELSE COALESCE((
        SELECT jsonb_object_agg(f.key, f.value) FROM jsonb_each(jsonb_build_object(
            'id', l.id,
            'title', l.name,
            'description', l.description,
            'status', CASE WHEN l.status = 'active' THEN 'active' ELSE 'draft' END,
            'type', coalesce(l.price_type, 'sale'),
            'starts_at', market.sale_stamp(l.starts_at),
            'ends_at', market.sale_stamp(l.ends_at),
            'created_at', market.sale_stamp(l.created_at),
            'updated_at', market.sale_stamp(coalesce(l.updated_at, l.created_at)),
            'deleted_at', NULL::text,
            'metadata', l.metadata,
            'rules', CASE WHEN l.eligible_groups IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('customer.groups.id', l.eligible_groups)
            END,
            'prices', CASE WHEN EXISTS (SELECT 1 FROM asked WHERE v = 'prices')
                THEN market.sale_prices(l.tenant, l.id, names)
            END)) f
        WHERE f.key IN (SELECT v FROM asked)), '{}'::jsonb)
    END
$$;

-- An instant has to spell out a date, a clock reading and a zone. Postgres takes looser spellings
-- against a reading of its own (a bare date takes the session zone) and aborts on an impossible one
-- in the middle of the insert, so anything else is refused before a row is filed.
CREATE FUNCTION market.sale_instant(raw text) RETURNS timestamptz
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN raw IS NULL OR raw COLLATE "C" !~
        '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]{1,6})?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$'
        THEN NULL ELSE raw::timestamptz
    END
$$;

-- The Admin create body is narrower than its validator suggests, so the parts this schema cannot
-- hold are refused rather than filed as something else: tiers are priced in usd only, which is what
-- market.put_tier accepts, and the only rule a list can be limited by is the customer groups it is
-- an audience for. A body that names nothing else keeps the defaults a draft sale list has, and an
-- empty prices array is a list with no prices yet instead of a refusal.
CREATE FUNCTION market.admin_sale_list(t text, data jsonb) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    list_key text := 'pl_' || replace(gen_random_uuid()::text, '-', '');
    entry jsonb;
    audience text[];
BEGIN
    IF jsonb_typeof(data) <> 'object'
        OR data - ARRAY['title','description','starts_at','ends_at','status','type','rules',
            'prices','metadata'] <> '{}' THEN RETURN 'invalid'; END IF;
    IF (jsonb_typeof(data->'title') = 'string' AND btrim(data->>'title') <> ''
        AND length(data->>'title') <= 256
        AND (NOT data ? 'description' OR (jsonb_typeof(data->'description') = 'string'
            AND length(data->>'description') <= 512))
        AND (NOT data ? 'status' OR data->>'status' IN ('active','draft'))
        AND COALESCE(data->>'type','sale') = 'sale'
        AND (data->'metadata' IS NULL OR data->'metadata' = 'null'::jsonb
            OR jsonb_typeof(data->'metadata') = 'object')
        AND coalesce(octet_length(data->>'starts_at'), 0) <= 64
        AND coalesce(octet_length(data->>'ends_at'), 0) <= 64) IS NOT TRUE THEN
        RETURN 'invalid';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_each(data) WHERE key IN ('starts_at','ends_at')
        AND value <> 'null'::jsonb AND market.sale_instant(value #>> '{}') IS NULL)
        THEN RETURN 'invalid'; END IF;
    IF data ? 'prices' AND (jsonb_typeof(data->'prices') <> 'array'
        OR jsonb_array_length(data->'prices') > 64) THEN RETURN 'invalid'; END IF;
    IF data ? 'rules' THEN
        IF jsonb_typeof(data->'rules') <> 'object'
            OR (data->'rules') - 'customer.groups.id' <> '{}' THEN RETURN 'invalid'; END IF;
        -- An empty record, or an audience with nobody in it, is a list with no restriction ahead of
        -- it, which is the same thing the column stores for a body that named no rules at all.
        IF data->'rules' ? 'customer.groups.id' THEN
            IF (jsonb_typeof(data#>'{rules,customer.groups.id}') = 'array'
                AND jsonb_array_length(data#>'{rules,customer.groups.id}') <= 32) IS NOT TRUE
                THEN RETURN 'invalid'; END IF;
            IF EXISTS (SELECT 1 FROM jsonb_array_elements(data#>'{rules,customer.groups.id}') g (v)
                WHERE jsonb_typeof(g.v) <> 'string') THEN RETURN 'invalid'; END IF;
            SELECT array_agg(g.id ORDER BY g.id) INTO audience FROM market.groups g
                WHERE g.tenant = t AND g.id IN (SELECT x.v FROM jsonb_array_elements_text(
                    data#>'{rules,customer.groups.id}') x (v));
            IF coalesce(cardinality(audience), 0) <>
                jsonb_array_length(data#>'{rules,customer.groups.id}') THEN RETURN 'invalid'; END IF;
        END IF;
    END IF;
    INSERT INTO market.pricelists (tenant, id, name, currency, description, status, metadata,
        eligible_groups, starts_at, ends_at, price_type, updated_at)
    VALUES (t, list_key, data->>'title', 'usd', coalesce(data->>'description',''),
        CASE WHEN data->>'status' = 'active' THEN 'active' ELSE 'inactive' END,
        CASE WHEN data->'metadata' IS NULL OR data->'metadata' = 'null'::jsonb
            THEN '{}'::jsonb ELSE data->'metadata' END,
        audience, market.sale_instant(data->>'starts_at'), market.sale_instant(data->>'ends_at'),
        coalesce(data->>'type','sale'), CURRENT_TIMESTAMP);
    FOR entry IN SELECT value FROM jsonb_array_elements(coalesce(data->'prices','[]'::jsonb)) LOOP
        IF jsonb_typeof(entry->'variant_id') <> 'string'
            OR NOT market.put_tier(t, entry->>'variant_id', list_key, entry - 'variant_id')
            THEN RAISE EXCEPTION 'price list % rejected', list_key USING ERRCODE = '22000'; END IF;
    END LOOP;
    RETURN list_key;
EXCEPTION WHEN foreign_key_violation THEN RETURN 'missing';
           WHEN data_exception OR check_violation THEN RETURN 'invalid';
END $$;

REVOKE ALL ON FUNCTION market.sale_stamp(timestamp with time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.price_set_id(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.sale_price_key(market.quantity_prices) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.sale_price_record(market.quantity_prices, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.sale_prices(text, text, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.sale_list_document(market.pricelists, jsonb, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.sale_instant(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION market.admin_sale_list(text, jsonb) FROM PUBLIC;
