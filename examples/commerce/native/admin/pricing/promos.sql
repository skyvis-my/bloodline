CREATE FUNCTION shop.pricing_promos_external(t text, id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN t <> 'demo' AND starts_with(id,t || ':') THEN substr(id,length(t) + 2) ELSE id END
$$;

CREATE FUNCTION shop.pricing_promos_key(t text, wanted text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT p.id FROM public.promotion p
    WHERE p.deleted_at IS NULL AND p.metadata #>> '{_bloodline,tenant}' = t
      AND (p.id = shop.pid(t,wanted) OR p.code = t || ':' || wanted)
    ORDER BY p.created_at DESC, p.id LIMIT 1
$$;

CREATE FUNCTION shop.pricing_promos_clock(stamp timestamptz) RETURNS text
LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT to_char(stamp AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
$$;

CREATE FUNCTION shop.pricing_promos_lane(t text, pid text, mid text, lane text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(
        jsonb_build_object('id',shop.pricing_promos_external(t,r.id),'attribute',r.attribute,'operator',r.operator,
            'values',coalesce(v.items,'[]'::jsonb)) ||
        CASE WHEN lane = 'rules' THEN '{}'::jsonb ELSE jsonb_build_object(
            'promotion_id',shop.pricing_promos_external(t,pid),'description',r.description,
            'attribute_id',r.attribute,'operator_label',CASE r.operator
                WHEN 'in' THEN 'In' WHEN 'eq' THEN 'Equals' WHEN 'ne' THEN 'Not In'
                WHEN 'gte' THEN 'Greater than or equal' END,
            'created_at',shop.pricing_promos_clock(r.created_at),
            'updated_at',shop.pricing_promos_clock(r.updated_at)) END
        ORDER BY r.created_at,r.id),'[]'::jsonb)
    FROM (
        SELECT promotion_rule_id FROM public.promotion_promotion_rule WHERE lane = 'rules' AND promotion_id = pid
        UNION ALL
        SELECT promotion_rule_id FROM public.application_method_buy_rules WHERE lane = 'buy_rules' AND application_method_id = mid
        UNION ALL
        SELECT promotion_rule_id FROM public.application_method_target_rules WHERE lane = 'target_rules' AND application_method_id = mid
    ) links
    JOIN public.promotion_rule r ON r.id = links.promotion_rule_id AND r.deleted_at IS NULL
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object('value',v.value) ||
            CASE WHEN lane = 'rules' THEN '{}'::jsonb ELSE jsonb_build_object(
                'id',shop.pricing_promos_external(t,v.id),'promotion_rule_id',shop.pricing_promos_external(t,r.id),'created_at',shop.pricing_promos_clock(v.created_at),
                'updated_at',shop.pricing_promos_clock(v.updated_at)) END ORDER BY v.created_at,v.id) AS items
        FROM public.promotion_rule_value v WHERE v.promotion_rule_id = r.id AND v.deleted_at IS NULL
    ) v
$$;

CREATE FUNCTION shop.pricing_promos_pick(doc jsonb, fields text, level integer DEFAULT 1)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    picked jsonb := '{}'::jsonb;
    member text;
    value jsonb;
    paths text;
BEGIN
    IF fields IS NULL OR jsonb_typeof(doc) NOT IN ('object','array') THEN RETURN doc; END IF;
    IF jsonb_typeof(doc) = 'array' THEN
        RETURN (SELECT coalesce(jsonb_agg(shop.pricing_promos_pick(item,fields,level) ORDER BY n),'[]'::jsonb)
                FROM jsonb_array_elements(doc) WITH ORDINALITY AS a(item,n));
    END IF;
    FOR member,value IN SELECT * FROM jsonb_each(doc) LOOP
        SELECT string_agg(substr(replace(path,'*',''),length(member)+2),',') INTO paths
        FROM unnest(string_to_array(fields,',')) AS p(path)
        WHERE left(replace(path,'*',''),length(member)+1) = member || '.';
        IF (level = 1 AND member = 'id')
            OR member = ANY(string_to_array(replace(fields,'*',''),',')) THEN
            picked := picked || jsonb_build_object(member,value);
        ELSIF paths IS NOT NULL THEN
            picked := picked || jsonb_build_object(member,shop.pricing_promos_pick(value,paths,level+1));
        END IF;
    END LOOP;
    RETURN picked;
END
$$;

CREATE FUNCTION shop.pricing_promos_fields(fields text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    key text;
BEGIN
    IF fields IS NULL THEN RETURN; END IF;
    IF octet_length(fields) > 1024 OR EXISTS (
        SELECT FROM unnest(string_to_array(fields,',')) AS f GROUP BY f HAVING count(*) > 1
    ) THEN PERFORM shop.reject(400); END IF;
    FOREACH key IN ARRAY string_to_array(fields,',') LOOP
        IF key !~ '^(id|code|is_automatic|is_tax_inclusive|type|status|limit|used|metadata|created_at|updated_at|deleted_at|object|\*?(campaign|application_method|rules)|\*application_method\.(buy_rules|target_rules)|campaign\.(id|name|description|campaign_identifier|starts_at|ends_at|created_at|updated_at|currency|budget(\.(id|type|limit|used|remaining|currency_code|attribute|created_at|updated_at))?)|application_method\.(id|type|target_type|allocation|target_selection_strategy|value|currency_code|description|max_quantity|line_item_min_quantity|apply_to_quantity|buy_rules_min_quantity)|((application_method\.(buy_rules|target_rules))|rules)(\.(id|attribute|operator|description|values(\.value)?))?)$' THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
    IF fields = '' THEN PERFORM shop.reject(400); END IF;
END
$$;

CREATE FUNCTION shop.pricing_promos_view(t text, pid text, fields text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    p public.promotion;
    method public.promotion_application_method;
    campaign jsonb;
    budget public.promotion_campaign_budget;
    application jsonb;
    internal jsonb;
BEGIN
    SELECT * INTO p FROM public.promotion WHERE id = pid AND deleted_at IS NULL
      AND metadata #>> '{_bloodline,tenant}' = t;
    IF NOT FOUND THEN RETURN NULL; END IF;
    internal := p.metadata->'_bloodline';
    SELECT * INTO method FROM public.promotion_application_method WHERE promotion_id = p.id AND deleted_at IS NULL;
    IF FOUND AND internal->>'legacy_method' <> 'true' THEN
        application := (to_jsonb(method) - ARRAY['raw_value','deleted_at']) || jsonb_build_object(
            'promotion_id',shop.pricing_promos_external(t,p.id),'description',internal->'description',
            'created_at',shop.pricing_promos_clock(method.created_at),'updated_at',shop.pricing_promos_clock(method.updated_at),
            'buy_rules',shop.pricing_promos_lane(t,p.id,method.id,'buy_rules'),
            'target_rules',shop.pricing_promos_lane(t,p.id,method.id,'target_rules'));
    END IF;
    IF p.campaign_id IS NOT NULL AND EXISTS (
        SELECT FROM public.promotion_campaign WHERE id = p.campaign_id AND deleted_at IS NULL
    ) THEN
        campaign := (shop.pricing_campaigns_entry(t,shop.pricing_promos_external(t,p.campaign_id),NULL)->'campaign')
            - 'promotions';
        SELECT * INTO budget FROM public.promotion_campaign_budget
        WHERE campaign_id = p.campaign_id AND deleted_at IS NULL;
        IF FOUND THEN
            campaign := campaign || jsonb_build_object('budget',(campaign->'budget') || jsonb_build_object(
                'remaining',CASE WHEN budget.type IN ('usage','spend') THEN budget."limit" - budget.used END,'created_at',shop.pricing_promos_clock(budget.created_at),
                'updated_at',shop.pricing_promos_clock(budget.updated_at)));
        END IF;
    END IF;
    RETURN shop.pricing_promos_pick(to_jsonb(p) - ARRAY['campaign_id'] || jsonb_build_object(
        'id',shop.pricing_promos_external(t,p.id),'code',internal->'code','metadata',internal->'metadata',
        'created_at',shop.pricing_promos_clock(p.created_at),'updated_at',shop.pricing_promos_clock(p.updated_at),
        'object','promotion','campaign',campaign,'application_method',application,
        'rules',shop.pricing_promos_lane(t,p.id,method.id,'rules')), fields);
END
$$;

CREATE FUNCTION shop.pricing_promos_number(doc jsonb, key text, lo numeric, hi numeric,
    whole boolean, required boolean DEFAULT false) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    value numeric;
BEGIN
    IF doc->>key IS NULL AND NOT required THEN RETURN NULL; END IF;
    IF jsonb_typeof(doc->key) IS DISTINCT FROM 'number' THEN PERFORM shop.reject(400); END IF;
    value := (doc->>key)::numeric;
    IF value < lo OR value > hi OR (whole AND value <> trunc(value)) THEN PERFORM shop.reject(400); END IF;
    RETURN value;
END
$$;

CREATE FUNCTION shop.pricing_promos_text(doc jsonb, key text, span integer, required boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    value text := doc->>key;
BEGIN
    IF value IS NULL AND NOT required THEN RETURN NULL; END IF;
    IF jsonb_typeof(doc->key) IS DISTINCT FROM 'string' OR octet_length(value) > span
        OR (required AND btrim(value) = '') THEN PERFORM shop.reject(400); END IF;
    RETURN value;
END
$$;

CREATE FUNCTION shop.pricing_promos_lane_insert(pid text, mid text, lane text, items jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    values_doc jsonb;
    term jsonb;
    attribute_name text;
    rule_id text;
    value_text text;
BEGIN
    IF items IS NULL OR items = 'null'::jsonb THEN RETURN; END IF;
    IF jsonb_typeof(items) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(items) > 32 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(item) <> 'object' OR item - ARRAY['attribute','operator','values','description'] <> '{}'::jsonb
            OR coalesce(item->>'operator','') NOT IN ('in','eq','ne','gte') THEN PERFORM shop.reject(400); END IF;
        attribute_name := shop.pricing_promos_text(item,'attribute',255,true);
        values_doc := item->'values';
        IF jsonb_typeof(values_doc) = 'string' THEN values_doc := jsonb_build_array(values_doc); END IF;
        IF jsonb_typeof(values_doc) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(values_doc) NOT BETWEEN 1 AND 32 THEN PERFORM shop.reject(400); END IF;
        rule_id := shop.uid('prorul_');
        INSERT INTO public.promotion_rule(id,attribute,operator,description,created_at,updated_at)
        SELECT rule_id,attribute_name,item->>'operator',shop.pricing_promos_text(item,'description',1024),stamp,stamp
        FROM (SELECT clock_timestamp() AS stamp) write;
        FOR term IN SELECT * FROM jsonb_array_elements(values_doc) LOOP
            IF jsonb_typeof(term) = 'string' THEN term := jsonb_build_object('value',term); END IF;
            IF jsonb_typeof(term) <> 'object' OR term - 'value' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
            value_text := shop.pricing_promos_text(term,'value',255,true);
            INSERT INTO public.promotion_rule_value(id,promotion_rule_id,value,created_at,updated_at)
            SELECT shop.uid('prorulval_'),rule_id,value_text,stamp,stamp
            FROM (SELECT clock_timestamp() AS stamp) write;
        END LOOP;
        CASE lane
        WHEN 'rules' THEN INSERT INTO public.promotion_promotion_rule VALUES (pid,rule_id);
        WHEN 'buy_rules' THEN INSERT INTO public.application_method_buy_rules VALUES (mid,rule_id);
        WHEN 'target_rules' THEN INSERT INTO public.application_method_target_rules VALUES (mid,rule_id);
        END CASE;
    END LOOP;
END
$$;

CREATE FUNCTION shop.pricing_promos_method(pid text, kind text, doc jsonb, making boolean, legacy boolean DEFAULT false)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    method public.promotion_application_method;
    combined jsonb;
    method_value numeric;
    maxq integer;
    minq integer;
    applyq integer;
    buymin integer;
    method_allocation text;
    strategy text;
    method_type text;
    target text;
BEGIN
    IF doc IS NULL AND NOT making THEN RETURN; END IF;
    IF jsonb_typeof(doc) IS DISTINCT FROM 'object' OR octet_length(doc::text) > 8192
        OR doc - ARRAY['type','target_type','value','currency_code','description','allocation',
                       'target_selection_strategy','max_quantity','line_item_min_quantity',
                       'apply_to_quantity','buy_rules_min_quantity','target_rules','buy_rules'] <> '{}'::jsonb
        OR (NOT making AND doc ?| ARRAY['target_rules','buy_rules'])
        OR (doc ? 'target_rules' AND jsonb_typeof(doc->'target_rules') <> 'array')
        OR (doc ? 'buy_rules' AND jsonb_typeof(doc->'buy_rules') <> 'array') THEN PERFORM shop.reject(400); END IF;
    SELECT * INTO method FROM public.promotion_application_method WHERE promotion_id = pid AND deleted_at IS NULL FOR UPDATE;
    combined := coalesce(to_jsonb(method),'{}'::jsonb) || doc;
    method_type := shop.pricing_promos_text(combined,'type',20,true);
    target := shop.pricing_promos_text(combined,'target_type',20,true);
    method_allocation := shop.pricing_promos_text(combined,'allocation',20);
    strategy := coalesce(shop.pricing_promos_text(combined,'target_selection_strategy',40),'most_expensive_first');
    method_value := shop.pricing_promos_number(combined,'value',0,100000000,false,true);
    maxq := shop.pricing_promos_number(combined,'max_quantity',0,1000000000,true);
    minq := shop.pricing_promos_number(combined,'line_item_min_quantity',1,1000000000,true);
    applyq := shop.pricing_promos_number(combined,'apply_to_quantity',0,1000000000,true);
    buymin := shop.pricing_promos_number(combined,'buy_rules_min_quantity',0,1000000000,true);
    PERFORM shop.pricing_promos_text(combined,'description',1024);
    PERFORM shop.pricing_promos_text(combined,'currency_code',255);
    IF kind <> 'buyget' AND strategy = 'cheapest_first' THEN RAISE SQLSTATE 'BC447'; END IF;
    IF making AND kind = 'buyget' AND (applyq IS NULL OR buymin IS NULL
        OR coalesce(doc->'buy_rules','[]'::jsonb) = '[]'::jsonb) THEN RAISE SQLSTATE 'BC448'; END IF;
    IF method_type NOT IN ('fixed','percentage') OR target NOT IN ('order','shipping_methods','items')
        OR (doc ? 'allocation' AND method_allocation IS NULL)
        OR (doc ? 'target_selection_strategy' AND doc->>'target_selection_strategy' IS NULL)
        OR (method_allocation IS NOT NULL AND method_allocation NOT IN ('each','across','once'))
        OR (target IN ('items','shipping_methods') AND method_allocation IS NULL)
        OR (NOT legacy AND method_type = 'percentage' AND (method_value <= 0 OR method_value > 100))
        OR strategy NOT IN ('most_expensive_first','cheapest_first')
        OR (minq IS NOT NULL AND (kind = 'buyget' OR target <> 'items'))
        OR (kind = 'buyget' AND (maxq IS NULL OR applyq IS NULL OR buymin IS NULL OR maxq < applyq))
        OR (method_allocation = 'across' AND maxq IS NOT NULL)
        OR (method_allocation IN ('each','once') AND maxq IS NULL)
        OR (method_allocation = 'once' AND target = 'order')
        OR (target = 'order' AND doc ? 'target_rules' AND doc->'target_rules' <> '[]'::jsonb)
        OR (making AND kind = 'buyget' AND
            (coalesce(doc->'target_rules','[]'::jsonb) = '[]'::jsonb OR coalesce(doc->'buy_rules','[]'::jsonb) = '[]'::jsonb)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF method.id IS NULL THEN
        method.id := shop.uid('proappmet_');
        INSERT INTO public.promotion_application_method(id,promotion_id,type,target_type,value,raw_value,currency_code,
                    max_quantity,apply_to_quantity,buy_rules_min_quantity,line_item_min_quantity,allocation,target_selection_strategy)
        VALUES (method.id,pid,method_type,target,method_value,shop.raw(method_value),combined->>'currency_code',
                maxq,applyq,buymin,minq,method_allocation,strategy);
    ELSE
        UPDATE public.promotion_application_method SET type = method_type,target_type = target,
            value = method_value,raw_value = shop.raw(method_value),
            currency_code = combined->>'currency_code', max_quantity = maxq,
            apply_to_quantity = applyq,buy_rules_min_quantity = buymin,line_item_min_quantity = minq,
            allocation = method_allocation,target_selection_strategy = strategy,
            updated_at = CURRENT_TIMESTAMP WHERE id = method.id;
    END IF;
    IF making THEN
        PERFORM shop.pricing_promos_lane_insert(pid,method.id,'target_rules',doc->'target_rules');
        PERFORM shop.pricing_promos_lane_insert(pid,method.id,'buy_rules',doc->'buy_rules');
    END IF;
END
$$;

CREATE FUNCTION shop.pricing_promos_campaign(t text, body jsonb, making boolean)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    external text;
    inline jsonb := body->'campaign';
BEGIN
    IF making AND jsonb_typeof(inline) = 'object' THEN
        IF body ? 'campaign_id' OR inline - ARRAY['name','campaign_identifier','description','budget','starts_at','ends_at'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        PERFORM shop.pricing_campaigns_draft(inline,true);
        SELECT shop.pricing_promos_external(t,c.id) INTO external
        FROM public.promotion_campaign c
        WHERE c.campaign_identifier = t || ':' || (inline->>'campaign_identifier') AND c.deleted_at IS NULL
        FOR UPDATE;
        IF external IS NULL THEN
            BEGIN
                external := shop.pricing_campaigns_create(t,inline,NULL)#>>'{campaign,id}';
            EXCEPTION WHEN SQLSTATE 'BC409' THEN
                SELECT shop.pricing_promos_external(t,c.id) INTO external
                FROM public.promotion_campaign c
                WHERE c.campaign_identifier = t || ':' || (inline->>'campaign_identifier') AND c.deleted_at IS NULL
                FOR UPDATE;
                IF NOT FOUND THEN RAISE; END IF;
            END;
        END IF;
    ELSE
        IF making AND inline IS NOT NULL AND inline <> 'null'::jsonb THEN PERFORM shop.reject(400); END IF;
        external := shop.pricing_promos_text(body,'campaign_id',32);
    END IF;
    IF external IS NULL THEN RETURN NULL; END IF;
    IF external !~ '^[A-Za-z0-9_-]{1,32}$' THEN PERFORM shop.reject(400); END IF;
    PERFORM 1 FROM public.promotion_campaign c WHERE c.id = shop.pid(t,external) AND c.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF making AND EXISTS (SELECT FROM public.promotion_campaign_budget b
        WHERE b.campaign_id = shop.pid(t,external) AND b.deleted_at IS NULL
          AND b.currency_code IS NOT NULL AND b.currency_code IS DISTINCT FROM nullif(body#>>'{application_method,currency_code}','')
    ) THEN PERFORM shop.reject(400); END IF;
    RETURN shop.pid(t,external);
END
$$;

CREATE FUNCTION shop.api_pricerules_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    legacy boolean := NOT (body ? 'application_method');
    pid text;
    external text;
    code text;
    kind text;
    state text;
    linked text;
    automatic boolean;
    inclusive boolean;
    usage_limit integer;
    rate numeric;
    minimum numeric;
    cap numeric;
    method jsonb;
    internal jsonb;
    fields text := (nullif(current_setting('shop.query', true), '')::jsonb)->>'fields';
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    PERFORM shop.pricing_promos_fields(fields);
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 65536 THEN
        PERFORM shop.reject(400);
    END IF;
    IF legacy THEN
        IF body - ARRAY['id','rate_bps','minimum','cap','active'] <> '{}'::jsonb
            OR jsonb_typeof(body->'active') IS DISTINCT FROM 'boolean' THEN PERFORM shop.reject(400); END IF;
        external := shop.pricing_promos_text(body,'id',32,true);
        IF external !~ '^[A-Za-z0-9_-]+$' THEN PERFORM shop.reject(400); END IF;
        code := external;
        rate := shop.pricing_promos_number(body,'rate_bps',0,10000,true,true);
        minimum := shop.pricing_promos_number(body,'minimum',0,100000000,true,true);
        cap := shop.pricing_promos_number(body,'cap',0,100000000,true,true);
        method := jsonb_build_object('type','percentage','target_type','order','value',rate / 100);
        kind := 'standard';
        state := CASE WHEN (body->>'active')::boolean THEN 'active' ELSE 'inactive' END;
    ELSE
        IF body - ARRAY['code','type','status','is_automatic','is_tax_inclusive','campaign','campaign_id',
                        'application_method','rules','limit','metadata','additional_data'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        external := 'promo_' || substr(shop.uid(''),1,24);
        code := shop.pricing_promos_text(body,'code',255,true);
        kind := shop.pricing_promos_text(body,'type',12,true);
        state := CASE WHEN body ? 'status' THEN shop.pricing_promos_text(body,'status',12,true) ELSE 'draft' END;
        method := body->'application_method';
        linked := shop.pricing_promos_campaign(t,body,true);
        rate := 0;
        minimum := 0;
        cap := 0;
    END IF;
    IF kind NOT IN ('standard','buyget') OR state NOT IN ('draft','active','inactive')
        OR (body ? 'is_automatic' AND jsonb_typeof(body->'is_automatic') <> 'boolean')
        OR (body ? 'is_tax_inclusive' AND jsonb_typeof(body->'is_tax_inclusive') <> 'boolean')
        OR jsonb_typeof(body->'metadata') NOT IN ('null','object')
        OR jsonb_typeof(body->'additional_data') NOT IN ('null','object') THEN PERFORM shop.reject(400); END IF;
    automatic := coalesce((body->>'is_automatic')::boolean,false);
    inclusive := coalesce((body->>'is_tax_inclusive')::boolean,false);
    usage_limit := shop.pricing_promos_number(body,'limit',0,100000000,true);
    IF automatic AND usage_limit IS NOT NULL THEN RAISE SQLSTATE 'BC449'; END IF;
    internal := jsonb_build_object('tenant',t,'code',code,'metadata',body->'metadata','description',method->'description',
        'legacy_method',legacy,'rate_bps',rate,'minimum',minimum,'cap',cap);
    pid := shop.pid(t,external);
    INSERT INTO public.promotion(id,code,type,status,campaign_id,is_automatic,is_tax_inclusive,"limit",metadata)
    VALUES (pid,t || ':' || code,kind,state,linked,automatic,inclusive,usage_limit,jsonb_build_object('_bloodline',internal));
    PERFORM shop.pricing_promos_method(pid,kind,method,true,legacy);
    PERFORM shop.pricing_promos_lane_insert(pid,NULL,'rules',body->'rules');
    IF legacy THEN
        RETURN shop.api_pricerules_get(t,who,external,'','',jsonb_strip_nulls(jsonb_build_object('fields',fields)));
    END IF;
    RETURN jsonb_build_object('promotion',shop.pricing_promos_view(t,pid,fields));
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409);
END
$$;

CREATE FUNCTION shop.api_pricerules_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    p public.promotion;
    fields text := shop.pricing_promos_text(body,'fields',2048);
    internal jsonb;
BEGIN
    IF rid = '' OR octet_length(rid) > 255 OR body - 'fields' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.pricing_promos_fields(fields);
    SELECT * INTO p FROM public.promotion WHERE id = shop.pricing_promos_key(t,rid);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    internal := p.metadata->'_bloodline';
    RETURN jsonb_build_object('promotion',shop.pricing_promos_view(t,p.id,fields),
        'price_rule',jsonb_build_object('id',shop.pricing_promos_external(t,p.id),
            'rate_bps',internal->'rate_bps','minimum',internal->'minimum','cap',internal->'cap',
            'active',p.status = 'active','created_at',p.created_at));
END
$$;

CREATE FUNCTION shop.pricing_promos_terms(body jsonb, key text, span integer)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb := body->key;
    item jsonb;
    result text[] := ARRAY[]::text[];
    value text;
BEGIN
    IF doc IS NULL THEN RETURN NULL; END IF;
    IF jsonb_typeof(doc) = 'string' THEN
        IF left(doc#>>'{}',1) = '[' THEN doc := (doc#>>'{}')::jsonb;
        ELSE doc := jsonb_build_array(doc); END IF;
    END IF;
    IF jsonb_typeof(doc) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(doc) NOT BETWEEN 1 AND 32 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(doc) LOOP
        value := item#>>'{}';
        IF jsonb_typeof(item) <> 'string' OR octet_length(value) > span OR value !~ '^[A-Za-z0-9_-]+$'
            OR (key = 'application_method.currency_code' AND value !~ '^[a-z]{2,8}$') THEN
            PERFORM shop.reject(400);
        END IF;
        result := array_append(result,value);
    END LOOP;
    RETURN result;
EXCEPTION WHEN invalid_text_representation THEN PERFORM shop.reject(400);
END
$$;

CREATE FUNCTION shop.api_pricerules_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    fields text := shop.pricing_promos_text(body,'fields',2048);
    wanted text := shop.pricing_promos_text(body,'q',255);
    sorter text := coalesce(shop.pricing_promos_text(body,'order',12),'-created_at');
    codes text[] := shop.pricing_promos_terms(body,'code',32);
    ids text[] := shop.pricing_promos_terms(body,'id',32);
    campaigns text[] := shop.pricing_promos_terms(body,'campaign_id',32);
    currencies text[] := shop.pricing_promos_terms(body,'application_method.currency_code',8);
    page_limit integer;
    page_offset integer;
BEGIN
    IF body - ARRAY['q','fields','order','limit','offset','code','id','campaign_id','application_method.currency_code']
        <> '{}'::jsonb OR sorter NOT IN ('id','-id','created_at','-created_at')
        OR (wanted IS NOT NULL AND (btrim(wanted) = '' OR strpos(wanted,'%') > 0))
        OR (body ? 'limit' AND coalesce(body->>'limit','') !~ '^[0-9]{1,7}$')
        OR (body ? 'offset' AND coalesce(body->>'offset','') !~ '^[0-9]{1,7}$') THEN PERFORM shop.reject(400); END IF;
    page_limit := coalesce((body->>'limit')::integer,50);
    page_offset := coalesce((body->>'offset')::integer,0);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.pricing_promos_fields(fields);
    RETURN (
        WITH matching AS MATERIALIZED (
            SELECT p.id,p.created_at
            FROM public.promotion p
            CROSS JOIN LATERAL (SELECT shop.pricing_promos_external(t,p.id) AS id,
                p.metadata #>> '{_bloodline,code}' AS code) visible
            WHERE p.deleted_at IS NULL AND p.metadata #>> '{_bloodline,tenant}' = t
              AND (codes IS NULL OR visible.code = ANY(codes) OR visible.id = ANY(codes))
              AND (ids IS NULL OR visible.id = ANY(ids))
              AND (campaigns IS NULL OR shop.pricing_promos_external(t,p.campaign_id) = ANY(campaigns))
              AND (currencies IS NULL OR EXISTS (SELECT FROM public.promotion_application_method m
                   WHERE m.promotion_id = p.id AND m.deleted_at IS NULL AND m.currency_code = ANY(currencies)))
              AND (wanted IS NULL OR NOT EXISTS (SELECT FROM regexp_split_to_table(lower(btrim(wanted)),'[[:space:]]+') AS q(word)
                   WHERE strpos(lower(visible.id || ' ' || visible.code),q.word) = 0))
        ), windowed AS (
            SELECT id,row_number() OVER by_requested AS seq FROM matching
            WINDOW by_requested AS (ORDER BY CASE WHEN sorter = 'id' THEN id END ASC,
                CASE WHEN sorter = '-id' THEN id END DESC,
                CASE WHEN sorter = 'created_at' THEN created_at END ASC,
                CASE WHEN sorter = '-created_at' THEN created_at END DESC,id)
            ORDER BY seq OFFSET page_offset LIMIT page_limit
        )
        SELECT jsonb_build_object('promotions',coalesce((SELECT jsonb_agg(shop.pricing_promos_view(t,id,fields) ORDER BY seq)
                    FROM windowed),'[]'::jsonb),'count',(SELECT count(*) FROM matching),
                'offset',page_offset,'limit',page_limit)
    );
END
$$;

CREATE FUNCTION shop.api_post_promotions_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    p public.promotion;
    internal jsonb;
    new_code text;
    kind text;
    state text;
    automatic boolean;
    inclusive boolean;
    usage_limit integer;
    linked text;
    rate numeric;
    minimum numeric;
    cap numeric;
    fields text := (nullif(current_setting('shop.query',true),'')::jsonb)->>'fields';
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    IF body ?& ARRAY['id','rate_bps','minimum','cap','active']
        AND body - ARRAY['id','rate_bps','minimum','cap','active'] = '{}'::jsonb THEN
        IF rid <> shop.pricing_promos_text(body,'id',32,true) OR rid !~ '^[A-Za-z0-9_-]+$'
            OR jsonb_typeof(body->'active') IS DISTINCT FROM 'boolean' THEN PERFORM shop.reject(400); END IF;
        rate := shop.pricing_promos_number(body,'rate_bps',0,10000,true,true);
        minimum := shop.pricing_promos_number(body,'minimum',0,100000000,true,true);
        cap := shop.pricing_promos_number(body,'cap',0,100000000,true,true);
        SELECT * INTO p FROM public.promotion WHERE id = shop.pid(t,rid) AND deleted_at IS NULL
            AND metadata #>> '{_bloodline,tenant}' = t FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        internal := (p.metadata->'_bloodline') || jsonb_build_object('rate_bps',rate,'minimum',minimum,'cap',cap);
        IF internal->>'legacy_method' = 'true' THEN
            PERFORM shop.pricing_promos_method(p.id,p.type,jsonb_build_object('value',rate / 100),false,true);
        END IF;
        UPDATE public.promotion SET metadata = jsonb_build_object('_bloodline',internal),
            status = CASE WHEN (body->>'active')::boolean THEN 'active' ELSE 'inactive' END,
            updated_at = CURRENT_TIMESTAMP WHERE id = p.id;
        RETURN shop.api_pricerules_get(t,who,rid,'','','{}'::jsonb);
    END IF;
    IF rid = '' OR octet_length(rid) > 255 OR jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR octet_length(body::text) > 65536
        OR body - ARRAY['code','type','status','is_automatic','is_tax_inclusive','campaign_id',
                       'application_method','limit','metadata','additional_data'] <> '{}'::jsonb
        OR (body ? 'is_automatic' AND jsonb_typeof(body->'is_automatic') <> 'boolean')
        OR (body ? 'is_tax_inclusive' AND jsonb_typeof(body->'is_tax_inclusive') <> 'boolean')
        OR jsonb_typeof(body->'metadata') NOT IN ('null','object')
        OR jsonb_typeof(body->'additional_data') NOT IN ('null','object')
        OR (body ? 'application_method' AND jsonb_typeof(body->'application_method') <> 'object') THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.pricing_promos_fields(fields);
    IF body ? 'campaign_id' THEN linked := shop.pricing_promos_campaign(t,body,false); END IF;
    SELECT * INTO p FROM public.promotion WHERE id = shop.pricing_promos_key(t,rid) AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND OR (p.id <> shop.pid(t,rid) AND p.code <> (t || ':' || rid)) THEN PERFORM shop.reject(404); END IF;
    internal := p.metadata->'_bloodline';
    new_code := CASE WHEN body ? 'code' THEN shop.pricing_promos_text(body,'code',255,true) ELSE internal->>'code' END;
    kind := CASE WHEN body ? 'type' THEN shop.pricing_promos_text(body,'type',12,true) ELSE p.type END;
    state := CASE WHEN body ? 'status' THEN shop.pricing_promos_text(body,'status',12,true) ELSE p.status END;
    automatic := coalesce((body->>'is_automatic')::boolean,p.is_automatic);
    inclusive := coalesce((body->>'is_tax_inclusive')::boolean,p.is_tax_inclusive);
    usage_limit := CASE WHEN body ? 'limit' THEN shop.pricing_promos_number(body,'limit',0,100000000,true) ELSE p."limit" END;
    IF kind NOT IN ('standard','buyget') OR state NOT IN ('draft','active','inactive')
        OR (automatic AND usage_limit IS NOT NULL) THEN PERFORM shop.reject(400); END IF;
    IF usage_limit IS NOT NULL AND usage_limit < p.used THEN RAISE SQLSTATE 'BC453'; END IF;
    IF body ? 'application_method' OR kind <> p.type THEN
        PERFORM shop.pricing_promos_method(p.id,kind,coalesce(body->'application_method','{}'::jsonb),false);
        IF body ? 'application_method' THEN internal := internal || '{"legacy_method":false}'::jsonb; END IF;
        IF (body->'application_method') ? 'description' THEN
            internal := internal || jsonb_build_object('description',body#>'{application_method,description}');
        END IF;
    END IF;
    IF body ? 'metadata' THEN internal := internal || jsonb_build_object('metadata',body->'metadata'); END IF;
    UPDATE public.promotion SET code = t || ':' || new_code,
        type = kind,status = state,is_automatic = automatic,is_tax_inclusive = inclusive,
        "limit" = usage_limit,campaign_id = CASE WHEN body ? 'campaign_id' THEN linked ELSE p.campaign_id END,
        metadata = jsonb_build_object('_bloodline',internal || jsonb_build_object('code',new_code)),
        updated_at = CURRENT_TIMESTAMP WHERE id = p.id;
    RETURN jsonb_build_object('promotion',shop.pricing_promos_view(t,p.id,fields));
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409);
END
$$;

CREATE FUNCTION shop.api_delete_promotions_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    p public.promotion;
    owned_rules text[];
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    IF rid = '' OR octet_length(rid) > 255 THEN PERFORM shop.reject(400); END IF;
    SELECT * INTO p FROM public.promotion WHERE id = shop.pricing_promos_key(t,rid) AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND OR (p.id <> shop.pid(t,rid) AND p.code <> (t || ':' || rid)) THEN PERFORM shop.reject(404); END IF;
    SELECT array_agg(promotion_rule_id) INTO owned_rules FROM (
        SELECT promotion_rule_id FROM public.promotion_promotion_rule WHERE promotion_id = p.id
        UNION
        SELECT r.promotion_rule_id FROM public.application_method_buy_rules r
            JOIN public.promotion_application_method m ON m.id = r.application_method_id WHERE m.promotion_id = p.id
        UNION
        SELECT r.promotion_rule_id FROM public.application_method_target_rules r
            JOIN public.promotion_application_method m ON m.id = r.application_method_id WHERE m.promotion_id = p.id
    ) rules;
    DELETE FROM public.promotion WHERE id = p.id;
    DELETE FROM public.promotion_rule r WHERE r.id = ANY(owned_rules)
      AND NOT EXISTS (SELECT FROM public.promotion_promotion_rule x WHERE x.promotion_rule_id = r.id)
      AND NOT EXISTS (SELECT FROM public.application_method_buy_rules x WHERE x.promotion_rule_id = r.id)
      AND NOT EXISTS (SELECT FROM public.application_method_target_rules x WHERE x.promotion_rule_id = r.id);
    RETURN jsonb_build_object('id',shop.pricing_promos_external(t,p.id),'object','promotion','deleted',true);
END
$$;

GRANT SELECT, INSERT, DELETE ON public.promotion TO shop;
GRANT UPDATE (code,type,status,campaign_id,is_automatic,is_tax_inclusive,"limit",metadata,updated_at) ON public.promotion TO shop;
GRANT SELECT, INSERT ON public.promotion_application_method TO shop;
GRANT UPDATE (type,target_type,value,raw_value,currency_code,max_quantity,apply_to_quantity,buy_rules_min_quantity,
    line_item_min_quantity,allocation,target_selection_strategy,updated_at) ON public.promotion_application_method TO shop;
GRANT SELECT, INSERT ON public.promotion_rule_value,public.promotion_promotion_rule,
    public.application_method_buy_rules,public.application_method_target_rules TO shop;
GRANT SELECT, INSERT, DELETE ON public.promotion_rule TO shop;
GRANT SELECT ON public.promotion_campaign TO shop;
