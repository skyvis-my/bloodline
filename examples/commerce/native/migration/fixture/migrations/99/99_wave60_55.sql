
SET search_path = market, pg_catalog;

-- Medusa files a promotion as its own record: a stable id that survives a code
-- edit, a mutable code, a status of its own, an application method carrying the
-- buy and target rule lanes, and an optional campaign link. The price rule row
-- keeps the columns the cart engine already reads and carries the promotion
-- document beside them, so a filed code still discounts a basket exactly as it
-- did while the Admin API answers with the Medusa shape.
ALTER TABLE market.price_rules
    ADD COLUMN IF NOT EXISTS promotion_code text
        CHECK (promotion_code IS NULL OR (btrim(promotion_code) <> ''
            AND octet_length(promotion_code) <= 255)),
    ADD COLUMN IF NOT EXISTS promotion_type text
        CHECK (promotion_type IS NULL OR promotion_type IN ('standard','buyget')),
    ADD COLUMN IF NOT EXISTS promotion_status text
        CHECK (promotion_status IS NULL OR promotion_status IN ('draft','active','inactive')),
    ADD COLUMN IF NOT EXISTS is_automatic boolean,
    ADD COLUMN IF NOT EXISTS is_tax_inclusive boolean,
    ADD COLUMN IF NOT EXISTS promotion_limit bigint
        CHECK (promotion_limit IS NULL OR promotion_limit BETWEEN 1 AND 100000000),
    ADD COLUMN IF NOT EXISTS promotion_used bigint NOT NULL DEFAULT 0
        CHECK (promotion_used BETWEEN 0 AND 100000000),
    ADD COLUMN IF NOT EXISTS promotion_method jsonb
        CHECK (promotion_method IS NULL OR jsonb_typeof(promotion_method) = 'object'),
    ADD COLUMN IF NOT EXISTS promotion_rules_doc jsonb
        CHECK (promotion_rules_doc IS NULL OR jsonb_typeof(promotion_rules_doc) = 'array'),
    ADD COLUMN IF NOT EXISTS promotion_metadata jsonb
        CHECK (promotion_metadata IS NULL OR jsonb_typeof(promotion_metadata) = 'object'),
    ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

CREATE INDEX IF NOT EXISTS price_rules_code_idx ON market.price_rules (tenant,promotion_code)
    WHERE promotion_code IS NOT NULL;

-- Medusa lists promotions newest first, and an id-or-code lookup has to answer with
-- one row deterministically, so both read paths share a stable order.
CREATE INDEX IF NOT EXISTS price_rules_recent_idx ON market.price_rules (tenant,created_at DESC,id);

CREATE OR REPLACE FUNCTION market.promotion_clock(stamp timestamp with time zone)
RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN stamp IS NULL THEN NULL
        ELSE to_char(stamp AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END
$$;

CREATE OR REPLACE FUNCTION market.promotion_stamp(width bigint) RETURNS text
LANGUAGE sql VOLATILE AS $$
    SELECT left(replace(gen_random_uuid()::text,'-',''),width::integer)
$$;

-- A rule lane reads back as objects: every rule carries its own id, every value
-- carries its own id, and a rule written as a bare string keeps the shape the rule
-- endpoints return. The attribute is kept twice, as the caller wrote it and as the
-- catalog name it matched, which is how a filed row replaces it later.
CREATE OR REPLACE FUNCTION market.promotion_lane(items jsonb, owner text)
RETURNS jsonb LANGUAGE sql VOLATILE AS $$
    SELECT jsonb_agg(jsonb_build_object(
            'id',built.rid,'promotion_id',owner,
            'attribute',rule->>'attribute','attribute_id',COALESCE(matched.attribute,rule->>'attribute'),
            'operator',rule->>'operator','description',NULLIF(rule->>'description',''),
            'operator_label',CASE rule->>'operator' WHEN 'in' THEN 'In' WHEN 'eq' THEN 'Equals'
                WHEN 'ne' THEN 'Not In' WHEN 'gt' THEN 'Greater than' WHEN 'gte'
                THEN 'Greater than or equal' WHEN 'lt' THEN 'Lower than'
                WHEN 'lte' THEN 'Lower than or equal' END,
            'created_at',market.promotion_clock(CURRENT_TIMESTAMP),
            'updated_at',market.promotion_clock(CURRENT_TIMESTAMP),
            'values',COALESCE(held.items,'[]'::jsonb)) ORDER BY place)
    FROM jsonb_array_elements(items) WITH ORDINALITY AS lane(rule,place)
    CROSS JOIN LATERAL (SELECT 'prorul_'||market.promotion_stamp(24) AS rid) built
    LEFT JOIN LATERAL (SELECT c.attribute FROM market.promotion_rule_attributes c
            WHERE c.path = rule->>'attribute' OR c.attribute = rule->>'attribute'
            ORDER BY c.rule_type,c.ordinal LIMIT 1) matched ON true
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object(
                'id','prorulval_'||market.promotion_stamp(24),'promotion_rule_id',built.rid,
                'value',listed.value,
                'created_at',market.promotion_clock(CURRENT_TIMESTAMP),
                'updated_at',market.promotion_clock(CURRENT_TIMESTAMP)) ORDER BY step) AS items
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(rule->'values')='array' THEN rule->'values'
            ELSE jsonb_build_array(rule->'values') END) WITH ORDINALITY AS listed(value,step)
        WHERE jsonb_typeof(listed.value)='string'
    ) held
    WHERE jsonb_typeof(lane.rule)='object'
$$;

-- The stored method is the promotion's own record: generated ids, the model default
-- for the selection strategy and nothing else invented. Allocation is nullable with
-- no default, so a method written without one reads back without one.
CREATE OR REPLACE FUNCTION market.promotion_method_doc(method jsonb, owner text)
RETURNS jsonb LANGUAGE sql VOLATILE AS $$
    SELECT jsonb_build_object(
        'id','proappmet_'||market.promotion_stamp(24),
        'promotion_id',owner,
        'description',CASE WHEN jsonb_typeof(method->'description')='string'
            THEN NULLIF(method->>'description','') END,
        'value',method->'value',
        'currency_code',CASE WHEN jsonb_typeof(method->'currency_code')='string'
            THEN NULLIF(method->>'currency_code','') END,
        'max_quantity',method->'max_quantity',
        'line_item_min_quantity',method->'line_item_min_quantity',
        'type',method->>'type',
        'target_type',method->>'target_type',
        'allocation',CASE WHEN jsonb_typeof(method->'allocation')='string'
            THEN method->>'allocation' END,
        'apply_to_quantity',method->'apply_to_quantity',
        'buy_rules_min_quantity',method->'buy_rules_min_quantity',
        'target_selection_strategy',COALESCE(NULLIF(method->>'target_selection_strategy',''),
            'most_expensive_first'),
        'created_at',market.promotion_clock(CURRENT_TIMESTAMP),
        'updated_at',market.promotion_clock(CURRENT_TIMESTAMP),
        'buy_rules',COALESCE(market.promotion_lane(method->'buy_rules',owner),'[]'::jsonb),
        'target_rules',COALESCE(market.promotion_lane(method->'target_rules',owner),'[]'::jsonb))
$$;

-- The entry point selects a promotion rule by four members and its values by value
-- alone, so a rule carried in the document is cut back to that projection.
CREATE OR REPLACE FUNCTION market.promotion_rule_cut(doc jsonb, lean boolean) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN lean IS NOT TRUE THEN doc ELSE jsonb_build_object(
            'id',doc->'id','attribute',doc->'attribute','operator',doc->'operator',
            'values',COALESCE((SELECT jsonb_agg(jsonb_build_object('value',held.value->'value')
                        ORDER BY place)
                    FROM jsonb_array_elements(doc->'values') WITH ORDINALITY AS held(value,place)),
                '[]'::jsonb)) END
$$;

-- One rule lane, read back: the rows filed in the rule table first, then the rules the
-- document carries that the table has no row for. A filed row wins because it is the
-- record the rule endpoints also edit, and the document is what a free-form attribute
-- leaves behind.
CREATE OR REPLACE FUNCTION market.promotion_rules_lane(t text, promo text, lane text,
        stored jsonb, lean boolean) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH filed AS (
        SELECT rule.id,rule.seq,rule.attribute,COALESCE(catalog.path,rule.attribute) AS path,
            rule.operator,rule.description,rule.created_at,rule.updated_at,rule.rule_values
        FROM market.promotion_rules rule
        LEFT JOIN market.promotion_rule_attributes catalog
            ON catalog.rule_type = rule.rule_type AND catalog.attribute = rule.attribute
        WHERE rule.tenant = t AND rule.promotion_id = promo AND rule.rule_type = lane
    ), shaped AS (
        SELECT 0 AS place,filed.seq AS step,jsonb_build_object(
                'id',filed.id,'promotion_id',promo,'attribute',filed.path,
                'attribute_id',filed.attribute,'operator',filed.operator,
                'operator_label',CASE filed.operator WHEN 'in' THEN 'In' WHEN 'eq' THEN 'Equals'
                    ELSE 'Not In' END,
                'description',filed.description,
                'created_at',market.promotion_clock(filed.created_at),
                'updated_at',market.promotion_clock(filed.updated_at),
                'values',COALESCE(held.items,'[]'::jsonb)) AS doc
        FROM filed
        CROSS JOIN LATERAL (
            SELECT jsonb_agg(jsonb_build_object(
                        'id','prorulval_'||substr(md5(filed.id||':'||step),1,24),
                        'promotion_rule_id',filed.id,'value',listed.value,
                        'label',COALESCE((SELECT o.label FROM market.rule_options(t,filed.attribute) o
                                    WHERE o.value = listed.value LIMIT 1),listed.value),
                        'created_at',market.promotion_clock(filed.created_at),
                        'updated_at',market.promotion_clock(filed.updated_at)) ORDER BY step) AS items
            FROM jsonb_array_elements_text(filed.rule_values) WITH ORDINALITY AS listed(value,step)
        ) held
        UNION ALL
        SELECT 1 AS place,seen.step,seen.doc
        FROM (
            SELECT (place - 1) AS step,item AS doc
            FROM jsonb_array_elements(CASE WHEN jsonb_typeof(stored)='array' THEN stored
                ELSE '[]'::jsonb END) WITH ORDINALITY AS kept(item,place)
            WHERE jsonb_typeof(kept.item)='object'
        ) seen
        WHERE NOT EXISTS (SELECT 1 FROM filed f
            WHERE f.attribute = seen.doc->>'attribute_id' OR f.path = seen.doc->>'attribute')
    )
    SELECT COALESCE(jsonb_agg(market.promotion_rule_cut(doc,lean) ORDER BY place,step),'[]'::jsonb)
    FROM shaped
$$;

-- A promotion answers with the campaign it is linked to, budget and all, in the same
-- campaign document the campaign routes publish.
CREATE OR REPLACE FUNCTION market.promotion_campaign(t text, promo text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN link.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id',link.id,'name',link.name,'description',link.description,
            'campaign_identifier',link.campaign_identifier,
            'starts_at',market.promotion_clock(link.starts_at),
            'ends_at',market.promotion_clock(link.ends_at),
            'created_at',market.promotion_clock(link.created_at),
            'updated_at',market.promotion_clock(link.updated_at),
            'currency',link.currency_code,
            'budget',link.purse) END
    FROM (
        SELECT c.id,COALESCE(c.name,c.title) AS name,c.description,c.campaign_identifier,
            c.starts_at,c.ends_at,c.created_at,c.updated_at,b.currency_code,
            CASE WHEN b.id IS NULL THEN NULL ELSE jsonb_build_object(
                'id',b.id,'type',b.type,'limit',b.amount,'used',b.used,
                'remaining',CASE WHEN b.amount IS NULL THEN NULL ELSE b.amount - b.used END,
                'currency_code',b.currency_code,
                'created_at',market.promotion_clock(b.created_at),
                'updated_at',market.promotion_clock(b.updated_at)) END AS purse
        FROM market.campaign_promotions m
        JOIN market.campaigns c ON c.tenant = m.tenant AND c.id = m.campaign_id
        LEFT JOIN market.campaign_budgets b ON b.tenant = m.tenant AND b.campaign_id = m.campaign_id
        WHERE m.tenant = t AND m.promotion_id = promo
        ORDER BY m.created_at DESC,c.id LIMIT 1
    ) link
$$;

-- The promotion document, built from the row alone. A price rule that predates the
-- promotion columns still answers with the type, status and automatic flag its cart
-- columns implied, so nothing that read the old shape loses a member, and a plain rate
-- rule keeps answering with no application method at all.
CREATE OR REPLACE FUNCTION market.promotion_view(t text, promo text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN held.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id',held.id,
            'code',COALESCE(held.promotion_code,held.id),
            'is_automatic',COALESCE(held.is_automatic,held.application_method IS NOT NULL),
            'is_tax_inclusive',COALESCE(held.is_tax_inclusive,false),
            'type',COALESCE(held.promotion_type,
                CASE WHEN held.buy_product IS NULL THEN 'standard' ELSE 'buyget' END),
            'status',COALESCE(held.promotion_status,
                CASE WHEN held.active THEN 'active' ELSE 'inactive' END),
            'limit',held.promotion_limit,
            'used',held.promotion_used,
            'metadata',held.promotion_metadata,
            'deleted_at',NULL,
            'created_at',market.promotion_clock(held.created_at),
            'updated_at',market.promotion_clock(held.updated_at),
            'object','promotion',
            'campaign',market.promotion_campaign(t,held.id),
            'application_method',CASE WHEN held.promotion_method IS NULL
                THEN held.application_method ELSE
                (held.promotion_method - 'buy_rules' - 'target_rules')
                || jsonb_build_object(
                    'buy_rules',market.promotion_rules_lane(t,held.id,'buy_rules',
                        held.promotion_method->'buy_rules',false),
                    'target_rules',market.promotion_rules_lane(t,held.id,'target_rules',
                        held.promotion_method->'target_rules',false)) END,
            'rules',market.promotion_rules_lane(t,held.id,'rules',held.promotion_rules_doc,true))
        END
    FROM (SELECT r.* FROM market.price_rules r WHERE r.tenant = t AND r.id = promo) held
$$;

-- The retrieve route takes an id or a code, and a code is mutable, so a lookup answers
-- with the newest row that carries it.
CREATE OR REPLACE FUNCTION market.promotion_key(t text, wanted text) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT r.id FROM market.price_rules r WHERE r.tenant = t
        AND (r.id = wanted OR r.promotion_code = wanted)
    ORDER BY r.created_at DESC,r.id LIMIT 1
$$;

-- The retrieve route reads by id or by code and answers with both records one row is: the
-- promotion document, cut to whatever fields were named, and the price rule the discount
-- engine prices with. A key the tenant does not own answers with no row at all.
CREATE OR REPLACE FUNCTION market.promotion_pick(doc jsonb, chosen text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH pieces AS (
        SELECT replace(split_part(term,'.',1),'*','') AS key,
            NULLIF(split_part(term,'.',2),'') AS sub,
            CASE WHEN NULLIF(split_part(term,'.',2),'') IS NULL
                THEN doc -> replace(split_part(term,'.',1),'*','')
                ELSE doc #> ARRAY[replace(split_part(term,'.',1),'*',''),split_part(term,'.',2)]
                END AS val
        FROM unnest(string_to_array(chosen,',')) term
    )
    SELECT CASE WHEN NULLIF(chosen,'') IS NULL THEN doc ELSE
        COALESCE(jsonb_build_object('id',doc->'id') || scalars || nested,'{}'::jsonb) END
    FROM (
        SELECT COALESCE((SELECT jsonb_object_agg(key,val) FROM (
                    SELECT DISTINCT ON (key) key,val FROM pieces
                    WHERE sub IS NULL AND val IS NOT NULL) flat),'{}'::jsonb) AS scalars,
            COALESCE((SELECT jsonb_object_agg(top.key,kept.deeper) FROM (
                        SELECT DISTINCT key FROM pieces WHERE sub IS NOT NULL) top
                    CROSS JOIN LATERAL (
                        SELECT jsonb_object_agg(p.sub,p.val) AS deeper FROM pieces p
                        WHERE p.key = top.key AND p.sub IS NOT NULL AND p.val IS NOT NULL) kept
                    WHERE kept.deeper IS NOT NULL),'{}'::jsonb) AS nested
    ) cut
$$;

CREATE OR REPLACE FUNCTION market.promotion_read(t text, wanted text, chosen text) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT json_build_object('promotion',
            market.promotion_pick(market.promotion_view(t,held.id),chosen),
        'price_rule',json_build_object('id',held.id,'rate_bps',held.rate_bps,
            'minimum',held.minimum,'cap',held.cap,'active',held.active,
            'created_at',held.created_at))::text
    FROM (SELECT r.id,r.rate_bps,r.minimum,r.cap,r.active,r.created_at FROM market.price_rules r
        WHERE r.tenant = t AND (r.id = wanted OR r.promotion_code = wanted)
        ORDER BY r.created_at DESC,r.id LIMIT 1) held
$$;

-- An Admin field projection: a scalar path keeps its member and one nested path keeps
-- only its child, which is what the fields contract on the retrieve and list routes
-- answers with. A leading star asks for the whole member. The entry point id survives. An
-- empty selection names no field at all, which is the whole document.


-- The invariants the promotion module holds an application method to, read off the
-- document the write would leave behind. `lanes` is true only on create, where the rule
-- lanes travel with the payload; a later update leaves them to the rule endpoints.
CREATE OR REPLACE FUNCTION market.promotion_guard(method jsonb, kind text, lanes boolean)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT sized.type IN ('fixed','percentage')
        AND sized.target IN ('items','order','shipping_methods')
        AND sized.value IS NOT NULL AND sized.value >= 0
        AND (sized.type <> 'percentage' OR (sized.value > 0 AND sized.value <= 100))
        AND sized.strategy IN ('most_expensive_first','cheapest_first')
        AND (kind = 'buyget' OR sized.strategy = 'most_expensive_first')
        AND (kind <> 'buyget' OR (sized.applyq IS NOT NULL AND sized.buymin IS NOT NULL
            AND sized.maxq IS NOT NULL AND sized.maxq >= sized.applyq))
        AND (sized.lineq IS NULL OR (kind <> 'buyget' AND sized.target = 'items'
            AND sized.lineq >= 1 AND sized.lineq = floor(sized.lineq)))
        AND (sized.allocation IS DISTINCT FROM 'across' OR sized.maxq IS NULL)
        AND (sized.target NOT IN ('items','shipping_methods')
            OR sized.allocation IN ('across','each','once'))
        AND (sized.allocation IS DISTINCT FROM 'each' AND sized.allocation IS DISTINCT FROM 'once'
            OR sized.maxq IS NOT NULL)
        AND (sized.allocation IS DISTINCT FROM 'once' OR sized.target <> 'order')
        AND (lanes IS NOT TRUE OR ((sized.target <> 'order' OR sized.targets = 0)
            AND (kind <> 'buyget' OR (sized.buys >= 1 AND sized.targets >= 1))))
    FROM (
        SELECT method->>'type' AS type,method->>'target_type' AS target,
            CASE WHEN jsonb_typeof(method->'value')='number' THEN (method->>'value')::numeric END AS value,
            COALESCE(NULLIF(method->>'target_selection_strategy',''),'most_expensive_first') AS strategy,
            NULLIF(method->>'allocation','') AS allocation,
            CASE WHEN jsonb_typeof(method->'max_quantity')='number'
                THEN (method->>'max_quantity')::numeric END AS maxq,
            CASE WHEN jsonb_typeof(method->'apply_to_quantity')='number'
                THEN (method->>'apply_to_quantity')::numeric END AS applyq,
            CASE WHEN jsonb_typeof(method->'buy_rules_min_quantity')='number'
                THEN (method->>'buy_rules_min_quantity')::numeric END AS buymin,
            CASE WHEN jsonb_typeof(method->'line_item_min_quantity')='number'
                THEN (method->>'line_item_min_quantity')::numeric END AS lineq,
            CASE WHEN jsonb_typeof(method->'buy_rules')='array'
                THEN jsonb_array_length(method->'buy_rules') ELSE 0 END AS buys,
            CASE WHEN jsonb_typeof(method->'target_rules')='array'
                THEN jsonb_array_length(method->'target_rules') ELSE 0 END AS targets
    ) sized
$$;

-- A rule lane the store can express is a catalog attribute whose values the tenant
-- already owns: those rows go through the same batch writer the rule endpoints use, in
-- the batches it takes, so the rule routes, the campaign link and the discount engine
-- all see one rule. An attribute the catalog has no name for, or a value the store does
-- not carry, stays in the document, which is what Medusa persists for a free-form rule.
CREATE OR REPLACE FUNCTION market.promotion_rule_file(t text, promo text, lane text,
        scope text, items jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    listed jsonb;
    verdict jsonb;
    ahead bigint := 1;
BEGIN
    IF items IS NULL OR jsonb_typeof(items) <> 'array' OR jsonb_array_length(items) = 0 THEN
        RETURN 'ok'; END IF;
    SELECT COALESCE(jsonb_agg(held.item ORDER BY held.place),'[]'::jsonb) INTO listed
    FROM (
        SELECT DISTINCT ON (matched.attribute) jsonb_build_object(
                'attribute',matched.attribute,'operator',item->>'operator',
                'values',CASE WHEN jsonb_typeof(item->'values')='array' THEN item->'values'
                    ELSE jsonb_build_array(item->'values') END)
            || CASE WHEN NULLIF(item->>'description','') IS NOT NULL
                    THEN jsonb_build_object('description',item->>'description')
                    ELSE '{}'::jsonb END AS item,place
        FROM jsonb_array_elements(items) WITH ORDINALITY AS seen(item,place)
        JOIN LATERAL (SELECT c.attribute FROM market.promotion_rule_attributes c
                WHERE c.rule_type = lane
                    AND (lane = 'rules' OR c.target_type = scope)
                    AND (c.path = seen.item->>'attribute' OR c.attribute = seen.item->>'attribute')
                    AND EXISTS (SELECT 1 FROM jsonb_array_elements(c.operators) o
                            WHERE o->>'id' = seen.item->>'operator')
                    AND jsonb_typeof(seen.item->'values') IN ('array','string')
                    AND jsonb_array_length(CASE WHEN jsonb_typeof(seen.item->'values')='array'
                            THEN seen.item->'values'
                            ELSE jsonb_build_array(seen.item->'values') END) BETWEEN 1 AND 32
                    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(
                            CASE WHEN jsonb_typeof(seen.item->'values')='array'
                                THEN seen.item->'values'
                                ELSE jsonb_build_array(seen.item->'values') END) e
                        WHERE NOT EXISTS (SELECT 1 FROM market.rule_options(t,c.attribute) o
                                WHERE o.value = e))
                ORDER BY c.ordinal LIMIT 1) matched ON true
    ) held;
    WHILE ahead <= jsonb_array_length(listed) LOOP
        verdict := market.promotion_rule_batch(t,promo,lane,scope,jsonb_build_object('create',
            (SELECT COALESCE(jsonb_agg(item ORDER BY place),'[]'::jsonb)
                FROM jsonb_array_elements(listed) WITH ORDINALITY AS batch(item,place)
                WHERE place BETWEEN ahead AND ahead + 15)));
        IF jsonb_typeof(verdict) = 'object' THEN
            ahead := ahead + 16;
        ELSIF verdict #>> '{}' IN ('invalid','missing','conflict') THEN RETURN verdict #>> '{}';
        ELSE RETURN 'invalid';
        END IF;
    END LOOP;
    RETURN 'ok';
END $$;

-- The campaign member is resolved before the promotion row is written. An id the tenant
-- does not own is a missing resource, and an inline campaign is filed with the columns
-- the campaign route files, so a linked list sees one campaign. A leading bang marks
-- the answer as a verdict instead of a campaign id.
CREATE OR REPLACE FUNCTION market.promotion_purse(t text, data jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    given jsonb := data->'campaign_id';
    inline jsonb := data->'campaign';
    title text;
    refer text;
    purse jsonb;
    stamp text;
BEGIN
    IF jsonb_typeof(given) = 'string' AND jsonb_typeof(inline) = 'object' THEN RETURN '!invalid'; END IF;
    IF jsonb_typeof(given) = 'string' THEN
        IF NOT EXISTS (SELECT 1 FROM market.campaigns
                WHERE tenant = t AND id = given #>>'{}') THEN RETURN '!missing'; END IF;
        IF EXISTS (SELECT 1 FROM market.campaign_budgets b
                WHERE b.tenant = t AND b.campaign_id = given #>>'{}'
                    AND b.currency_code IS NOT NULL
                    AND b.currency_code IS DISTINCT FROM
                        NULLIF(data->'application_method'->>'currency_code',''))
            THEN RETURN '!invalid'; END IF;
        RETURN given #>>'{}';
    END IF;
    IF inline IS NULL OR jsonb_typeof(inline) <> 'object' THEN RETURN ''; END IF;
    title := NULLIF(btrim(inline->>'name'),'');
    refer := NULLIF(btrim(inline->>'campaign_identifier'),'');
    IF title IS NULL OR refer IS NULL OR octet_length(title) > 255 OR octet_length(refer) > 255 THEN
        RETURN '!invalid'; END IF;
    purse := inline->'budget';
    IF jsonb_typeof(purse) = 'object' AND NULLIF(purse->>'currency_code','') IS NOT NULL
        AND NULLIF(purse->>'currency_code','') IS DISTINCT FROM
            NULLIF(data->'application_method'->>'currency_code','')
        THEN RETURN '!invalid'; END IF;
    -- A campaign identifier names one campaign per tenant, so an inline campaign that
    -- the tenant already filed is linked again instead of colliding with itself.
    SELECT c.id INTO stamp FROM market.campaigns c
        WHERE c.tenant = t AND c.campaign_identifier = refer ORDER BY c.created_at LIMIT 1;
    IF stamp IS NOT NULL THEN
        IF jsonb_typeof(purse) = 'object' AND EXISTS (SELECT 1 FROM market.campaign_budgets b
                WHERE b.tenant = t AND b.campaign_id = stamp AND b.currency_code IS NOT NULL
                    AND b.currency_code IS DISTINCT FROM
                        NULLIF(data->'application_method'->>'currency_code','')
                    AND NULLIF(purse->>'currency_code','') IS DISTINCT FROM
                        NULLIF(data->'application_method'->>'currency_code',''))
            THEN RETURN '!invalid'; END IF;
        RETURN stamp;
    END IF;
    stamp := 'procamp_'||market.promotion_stamp(24);
    INSERT INTO market.campaigns (tenant,id,title,name,campaign_identifier,rate_bps,description,
            starts_at,ends_at)
        VALUES (t,stamp,title,title,refer,0,NULLIF(inline->>'description',''),
            CASE WHEN jsonb_typeof(inline->'starts_at')='string'
                THEN NULLIF(inline->>'starts_at','')::timestamptz END,
            CASE WHEN jsonb_typeof(inline->'ends_at')='string'
                THEN NULLIF(inline->>'ends_at','')::timestamptz END);
    IF jsonb_typeof(purse) = 'object' AND purse->>'type' IN ('spend','usage') THEN
        INSERT INTO market.campaign_budgets (tenant,id,campaign_id,type,used,amount,currency_code)
            VALUES (t,'probudg_'||market.promotion_stamp(24),stamp,purse->>'type',0,
                CASE WHEN jsonb_typeof(purse->'limit')='number'
                    THEN (purse->>'limit')::numeric::bigint END,
                CASE WHEN purse->>'type' = 'spend' THEN NULLIF(purse->>'currency_code','') END);
    END IF;
    RETURN stamp;
EXCEPTION WHEN unique_violation THEN RETURN '!conflict';
          WHEN foreign_key_violation THEN RETURN '!missing';
          WHEN check_violation OR invalid_text_representation THEN RETURN '!invalid';
END $$;

CREATE OR REPLACE FUNCTION market.promotion_target(t text, given jsonb) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN given IS NULL OR jsonb_typeof(given) <> 'string' THEN ''
        WHEN NOT EXISTS (SELECT 1 FROM market.campaigns WHERE tenant = t AND id = given #>>'{}')
            THEN '!missing'
        ELSE given #>>'{}' END
$$;

CREATE OR REPLACE FUNCTION market.promotion_make(t text, data jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    code text;
    kind text;
    state text;
    method jsonb;
    rules jsonb;
    doc jsonb;
    linked text;
    stamp text;
    verdict text;
    buy text;
    gift text;
    lane text;
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object'
        OR jsonb_typeof(data->'code') IS DISTINCT FROM 'string'
        OR jsonb_typeof(data->'type') IS DISTINCT FROM 'string'
        OR jsonb_typeof(data->'application_method') IS DISTINCT FROM 'object' THEN
        RETURN 'invalid'; END IF;
    code := data->>'code';
    IF btrim(code) = '' OR octet_length(code) > 255 THEN RETURN 'invalid'; END IF;
    kind := data->>'type';
    state := COALESCE(NULLIF(data->>'status',''),'draft');
    IF kind NOT IN ('standard','buyget') OR state NOT IN ('draft','active','inactive') THEN
        RETURN 'invalid'; END IF;
    IF data ? 'is_automatic' AND jsonb_typeof(data->'is_automatic') <> 'boolean' THEN
        RETURN 'invalid'; END IF;
    IF data ? 'is_tax_inclusive' AND jsonb_typeof(data->'is_tax_inclusive') <> 'boolean' THEN
        RETURN 'invalid'; END IF;
    IF data ? 'limit' AND jsonb_typeof(data->'limit') NOT IN ('number','null') THEN
        RETURN 'invalid'; END IF;
    IF data ? 'metadata' AND jsonb_typeof(data->'metadata') NOT IN ('object','null') THEN
        RETURN 'invalid'; END IF;
    IF data->>'is_automatic' = 'true' AND jsonb_typeof(data->'limit') = 'number' THEN
        RETURN 'invalid'; END IF;
    rules := data->'rules';
    IF rules IS NOT NULL AND (jsonb_typeof(rules) <> 'array' OR jsonb_array_length(rules) > 32) THEN
        RETURN 'invalid'; END IF;
    method := data->'application_method';

    linked := market.promotion_purse(t,data);
    IF left(linked,1) = '!' THEN RETURN substr(linked,2); END IF;

    stamp := 'promo_'||market.promotion_stamp(24);
    doc := market.promotion_method_doc(method,stamp);
    IF market.promotion_guard(doc,kind,true) IS NOT TRUE THEN RETURN 'invalid'; END IF;

    -- The cart reads its own columns, so a buyget pair the store can price keeps the
    -- payload shape the discount engine joins on, and a fixed amount stays readable as
    -- a coupon. Anything else is a promotion the cart does not apply yet.
    buy := method#>>'{buy_rules,0,values,0}';
    gift := method#>>'{target_rules,0,values,0}';
    IF kind = 'buyget' AND buy IS NOT NULL AND gift IS NOT NULL AND buy <> gift
        AND EXISTS (SELECT 1 FROM market.products WHERE tenant = t AND id = buy)
        AND EXISTS (SELECT 1 FROM market.products WHERE tenant = t AND id = gift) THEN
        INSERT INTO market.price_rules (tenant,id,rate_bps,buy_product,gift_product,application_method)
            VALUES (t,stamp,0,buy,gift,method);
    ELSE
        INSERT INTO market.price_rules (tenant,id,rate_bps,application_method)
            VALUES (t,stamp,0,CASE WHEN method->>'type' = 'fixed' THEN method END);
    END IF;

    UPDATE market.price_rules SET
        promotion_code = code,promotion_type = kind,promotion_status = state,
        is_automatic = COALESCE((data->>'is_automatic')::boolean,false),
        is_tax_inclusive = COALESCE((data->>'is_tax_inclusive')::boolean,false),
        promotion_limit = CASE WHEN jsonb_typeof(data->'limit')='number'
                THEN (data->>'limit')::numeric::bigint END,
        promotion_used = 0,
        promotion_method = doc,
        promotion_rules_doc = market.promotion_lane(rules,stamp),
        promotion_metadata = CASE WHEN jsonb_typeof(data->'metadata')='object' THEN data->'metadata' END,
        active = state = 'active',
        updated_at = CURRENT_TIMESTAMP
        WHERE tenant = t AND id = stamp;

    FOREACH lane IN ARRAY ARRAY['rules','target_rules','buy_rules'] LOOP
        verdict := CASE WHEN lane = 'rules' THEN market.promotion_rule_file(t,stamp,lane,'',rules)
            ELSE market.promotion_rule_file(t,stamp,lane,
                CASE WHEN method->>'target_type' = 'shipping_methods'
                    THEN 'shipping-methods' ELSE 'items' END,method->lane) END;
        IF verdict <> 'ok' THEN RETURN verdict; END IF;
    END LOOP;

    IF linked <> '' THEN
        INSERT INTO market.campaign_promotions (tenant,campaign_id,promotion_id)
            VALUES (t,linked,stamp);
    END IF;

    RETURN jsonb_build_object('promotion',market.promotion_view(t,stamp))::text;
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
          WHEN foreign_key_violation THEN RETURN 'missing';
          WHEN check_violation OR invalid_text_representation THEN RETURN 'invalid';
END $$;

-- An update patch is partial and strict about its members. The rule lanes are not among
-- them, because the rule endpoints own them, and a member that is written replaces the
-- stored one, including an explicit null that clears it.
CREATE OR REPLACE FUNCTION market.promotion_edit(t text, wanted text, data jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    stamp text;
    held market.price_rules%ROWTYPE;
    method jsonb;
    patch jsonb;
    code text;
    state text;
    kind text;
    linked text;
BEGIN
    IF jsonb_typeof(data) <> 'object' THEN RETURN 'invalid'; END IF;
    stamp := market.promotion_key(t,wanted);
    IF stamp IS NULL THEN RETURN 'missing'; END IF;
    SELECT * INTO held FROM market.price_rules WHERE tenant = t AND id = stamp FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;

    IF data ? 'campaign' OR data ? 'rules' OR data ? 'used' THEN RETURN 'invalid'; END IF;
    IF data ? 'code' THEN
        IF jsonb_typeof(data->'code') <> 'string' THEN RETURN 'invalid'; END IF;
        code := data->>'code';
        IF btrim(code) = '' OR octet_length(code) > 255 THEN RETURN 'invalid'; END IF;
    END IF;
    IF data ? 'type' AND data->>'type' NOT IN ('standard','buyget') THEN RETURN 'invalid'; END IF;
    IF data ? 'status' AND data->>'status' NOT IN ('draft','active','inactive') THEN
        RETURN 'invalid'; END IF;
    IF data ? 'is_automatic' AND jsonb_typeof(data->'is_automatic') <> 'boolean' THEN
        RETURN 'invalid'; END IF;
    IF data ? 'is_tax_inclusive' AND jsonb_typeof(data->'is_tax_inclusive') <> 'boolean' THEN
        RETURN 'invalid'; END IF;
    IF data ? 'limit' AND jsonb_typeof(data->'limit') NOT IN ('number','null') THEN
        RETURN 'invalid'; END IF;
    IF (data->>'is_automatic' = 'true' OR held.is_automatic IS TRUE)
        AND jsonb_typeof(data->'limit') = 'number' THEN RETURN 'invalid'; END IF;
    IF data ? 'metadata' AND jsonb_typeof(data->'metadata') NOT IN ('object','null') THEN
        RETURN 'invalid'; END IF;
    IF data ? 'campaign_id' AND jsonb_typeof(data->'campaign_id') NOT IN ('string','null') THEN
        RETURN 'invalid'; END IF;

    IF data ? 'application_method' THEN
        IF jsonb_typeof(data->'application_method') <> 'object' THEN RETURN 'invalid'; END IF;
        method := data->'application_method';
        IF method - ARRAY['description','value','currency_code','max_quantity',
                'line_item_min_quantity','type','target_type','allocation','apply_to_quantity',
                'buy_rules_min_quantity','target_selection_strategy'] <> '{}'::jsonb THEN
            RETURN 'invalid'; END IF;
        IF method ? 'type' AND method->>'type' NOT IN ('fixed','percentage') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'target_type'
                AND method->>'target_type' NOT IN ('items','order','shipping_methods') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'allocation' AND method->>'allocation' NOT IN ('across','each','once') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'target_selection_strategy' AND method->>'target_selection_strategy'
                NOT IN ('most_expensive_first','cheapest_first') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'value' AND jsonb_typeof(method->'value') <> 'number' THEN RETURN 'invalid'; END IF;
        IF method ? 'description'
                AND jsonb_typeof(method->'description') NOT IN ('string','null') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'currency_code'
                AND jsonb_typeof(method->'currency_code') NOT IN ('string','null') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'max_quantity'
                AND jsonb_typeof(method->'max_quantity') NOT IN ('number','null') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'apply_to_quantity'
                AND jsonb_typeof(method->'apply_to_quantity') NOT IN ('number','null') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'buy_rules_min_quantity'
                AND jsonb_typeof(method->'buy_rules_min_quantity') NOT IN ('number','null') THEN
            RETURN 'invalid'; END IF;
        IF method ? 'line_item_min_quantity'
                AND jsonb_typeof(method->'line_item_min_quantity') NOT IN ('number','null') THEN
            RETURN 'invalid'; END IF;
    END IF;

    kind := COALESCE(NULLIF(data->>'type',''),held.promotion_type,
        CASE WHEN held.buy_product IS NULL THEN 'standard' ELSE 'buyget' END);
    state := COALESCE(NULLIF(data->>'status',''),held.promotion_status,
        CASE WHEN held.active THEN 'active' ELSE 'inactive' END);

    IF method IS NOT NULL THEN
        patch := COALESCE(held.promotion_method,
            CASE WHEN held.application_method IS NULL THEN NULL
                ELSE market.promotion_method_doc(held.application_method,stamp) END,
            '{}'::jsonb);
        -- A member the patch does not carry keeps its stored value, and one it does
        -- carries replaces it, an explicit null included, which is exactly what the
        -- jsonb merge below expresses.
        patch := patch
            || CASE WHEN method ? 'description' THEN
                    jsonb_build_object('description',NULLIF(method->>'description',''))
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'currency_code' THEN
                    jsonb_build_object('currency_code',NULLIF(method->>'currency_code',''))
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'type' THEN
                    jsonb_build_object('type',method->>'type') ELSE '{}'::jsonb END
            || CASE WHEN method ? 'target_type' THEN
                    jsonb_build_object('target_type',method->>'target_type')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'allocation' THEN
                    jsonb_build_object('allocation',method->>'allocation')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'value' THEN jsonb_build_object('value',method->'value')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'max_quantity'
                    THEN jsonb_build_object('max_quantity',method->'max_quantity')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'line_item_min_quantity' THEN
                    jsonb_build_object('line_item_min_quantity',method->'line_item_min_quantity')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'apply_to_quantity' THEN
                    jsonb_build_object('apply_to_quantity',method->'apply_to_quantity')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'buy_rules_min_quantity' THEN
                    jsonb_build_object('buy_rules_min_quantity',method->'buy_rules_min_quantity')
                    ELSE '{}'::jsonb END
            || CASE WHEN method ? 'target_selection_strategy' THEN
                    jsonb_build_object('target_selection_strategy',
                        method->'target_selection_strategy')
                    ELSE '{}'::jsonb END;
        patch := jsonb_set(patch,'{updated_at}',
            to_jsonb(market.promotion_clock(CURRENT_TIMESTAMP)),true);
        IF market.promotion_guard(patch,kind,false) IS NOT TRUE THEN RETURN 'invalid'; END IF;
    END IF;

    UPDATE market.price_rules SET
        promotion_code = COALESCE(code,COALESCE(promotion_code,id)),
        promotion_type = kind,
        promotion_status = state,
        is_automatic = CASE WHEN data ? 'is_automatic' THEN data->>'is_automatic' = 'true'
                ELSE is_automatic END,
        is_tax_inclusive = CASE WHEN data ? 'is_tax_inclusive' THEN data->>'is_tax_inclusive' = 'true'
                ELSE is_tax_inclusive END,
        promotion_limit = CASE WHEN data ? 'limit' THEN
                CASE WHEN jsonb_typeof(data->'limit')='number'
                    THEN (data->>'limit')::numeric::bigint END
                ELSE promotion_limit END,
        promotion_metadata = CASE WHEN jsonb_typeof(data->'metadata')='object' THEN data->'metadata'
                WHEN data ? 'metadata' THEN NULL ELSE promotion_metadata END,
        promotion_method = COALESCE(patch,promotion_method),
        active = CASE WHEN data ? 'status' THEN state = 'active' ELSE active END,
        updated_at = CURRENT_TIMESTAMP
        WHERE tenant = t AND id = stamp;

    IF data ? 'campaign_id' THEN
        linked := market.promotion_target(t,data->'campaign_id');
        IF left(linked,1) = '!' THEN RETURN substr(linked,2); END IF;
        DELETE FROM market.campaign_promotions WHERE tenant = t AND promotion_id = stamp;
        IF linked <> '' THEN
            INSERT INTO market.campaign_promotions (tenant,campaign_id,promotion_id)
                VALUES (t,linked,stamp);
        END IF;
    END IF;

    RETURN jsonb_build_object('promotion',market.promotion_view(t,stamp))::text;
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
          WHEN foreign_key_violation THEN RETURN 'missing';
          WHEN check_violation OR invalid_text_representation THEN RETURN 'invalid';
END $$;

-- A withdrawn promotion takes its campaign links with it: the link points at the
-- promotion and no cascade removes it. The rule rows hang off the promotion and do. The
-- id it hands back is the record that went away, so a lookup by code reports the id, and
-- a key the tenant does not own answers with nothing to delete.
CREATE OR REPLACE FUNCTION market.promotion_drop(t text, wanted text) RETURNS text
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    stamp text := market.promotion_key(t,wanted);
BEGIN
    IF stamp IS NULL THEN RETURN ''; END IF;
    DELETE FROM market.campaign_promotions WHERE tenant = t AND promotion_id = stamp;
    DELETE FROM market.price_rules WHERE tenant = t AND id = stamp;
    RETURN stamp;
END $$;

-- Rows the promotion path filed before it kept a document answered with an echo of the
-- request, so their promotion columns are written out once here: the code, type, status
-- and automatic flag the cart columns implied, and an application method carrying the
-- stable ids the read contract answers with.
UPDATE market.price_rules SET
    promotion_code = id,
    promotion_type = CASE WHEN buy_product IS NULL THEN 'standard' ELSE 'buyget' END,
    promotion_status = CASE WHEN active THEN 'active' ELSE 'inactive' END,
    is_automatic = true,
    is_tax_inclusive = false,
    promotion_used = 0,
    promotion_method = market.promotion_method_doc(application_method,id),
    updated_at = created_at
    WHERE promotion_method IS NULL AND application_method IS NOT NULL;
