-- Map the admin list names to the Medusa models whose fields the API can advertise.
CREATE OR REPLACE FUNCTION shop.native_view_models()
RETURNS TABLE(entity text, model text)
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    VALUES ('api_keys','api_key'), ('carts','cart'), ('campaigns','promotion_campaign'),
           ('channels','sales_channel'), ('collections','product_collection'),
           ('customers','customer'), ('exchanges','order_exchange'),
           ('fulfillment_providers','fulfillment_provider'), ('fulfillment_sets','fulfillment_set'),
           ('fulfillments','fulfillment'), ('groups','customer_group'), ('inventory_items','inventory_item'),
           ('locations','stock_location'), ('orders','order'), ('prices','price'),
           ('pricelists','price_list'), ('products','product'), ('promotions','promotion'),
           ('reasons','return_reason'), ('refundreasons','refund_reason'), ('refunds','refund'),
           ('regions','region'), ('reservations','reservation_item'), ('returns','return'),
           ('service_zones','service_zone'), ('shipping_options','shipping_option'),
           ('shipping_profiles','shipping_profile'), ('shippingtypes','shipping_option_type'),
           ('stock_levels','inventory_level'), ('stores','store'), ('taxonomy','product_category'),
           ('taxrates','tax_rate'), ('translations','translation'), ('users','user'),
           ('variants','product_variant'), ('zones','tax_region')
$$;

CREATE FUNCTION shop.native_view_entity(raw text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE named text;
BEGIN
    IF raw IS NULL OR raw COLLATE "C" !~ '^[A-Za-z][A-Za-z0-9_-]{0,63}$' THEN PERFORM shop.reject(400); END IF;
    named := lower(replace(raw COLLATE "C", '-', '_'));
    IF NOT EXISTS (SELECT FROM shop.native_view_models() m WHERE m.entity = named) THEN PERFORM shop.reject(400); END IF;
    RETURN named;
END $$;

CREATE OR REPLACE FUNCTION shop.native_view_columns(t text, named text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    WITH relations(entity, key, field, model) AS (
        VALUES ('products','collection_id','collection','product_collection'),
               ('products','type_id','type','product_type'),
               ('products','shipping_profile_id','shipping_profile','shipping_profile'),
               ('stock_levels','inventory_item_id','inventory_item','inventory_item'),
               ('stock_levels','location_id','location','stock_location'),
               ('locations','address_id','address','stock_location_address'),
               ('reservations','inventory_item_id','inventory_item','inventory_item'),
               ('reservations','location_id','location','stock_location'),
               ('orders','sales_channel_id','sales_channel','sales_channel'),
               ('orders','customer_id','customer','customer'),
               ('orders','shipping_address_id','shipping_address','order_address'),
               ('orders','billing_address_id','billing_address','order_address'),
               ('orders','region_id','region','region'),
               ('promotions','campaign_id','campaign','promotion_campaign')
    ), sources(relation, model) AS (
        SELECT NULL::text, m.model FROM shop.native_view_models() m WHERE m.entity = named
        UNION ALL SELECT r.field, r.model FROM relations r WHERE r.entity = named
    ), virtual(entity, field, data_type) AS (
        -- These are values projected by the corresponding admin API.
        VALUES ('products','stock','number'), ('products','unit_price','currency'),
               ('stock_levels','available','number'), ('stock_levels','reserved','number'),
               ('stock_levels','incoming','number'), ('orders','total','currency'),
               ('orders','payment_status','string'), ('orders','fulfillment_status','string')
    ), fields(field, column_name, data_type, position, nested) AS (
        SELECT concat(s.relation || '.', a.attname), a.attname,
               CASE
                   WHEN a.attname IN ('display_id','custom_display_id') THEN 'string'
                   WHEN a.attname ~ '(total|amount|price)$' THEN 'currency'
                   WHEN a.atttypid IN ('timestamp'::regtype,'timestamptz'::regtype,'date'::regtype) THEN 'date'
                   WHEN a.atttypid IN ('int2'::regtype,'int4'::regtype,'int8'::regtype,
                                       'numeric'::regtype,'float4'::regtype,'float8'::regtype) THEN 'number'
                   WHEN a.atttypid = 'bool'::regtype THEN 'boolean'
                   WHEN a.atttypid IN ('json'::regtype,'jsonb'::regtype) THEN 'object'
                   ELSE 'string'
               END,
               a.attnum, s.relation IS NOT NULL
        FROM sources s
        JOIN pg_catalog.pg_attribute a ON a.attrelid = to_regclass('public.' || quote_ident(s.model))
        WHERE a.attnum > 0 AND NOT a.attisdropped
          AND a.attname !~ '(^raw_|_link$)'
          AND a.attname NOT IN ('tenant','token','salt','deleted_at')
          AND (s.relation IS NOT NULL OR NOT EXISTS (
                SELECT FROM relations r WHERE r.entity = named AND r.key = a.attname))
        UNION ALL
        SELECT v.field, v.field, v.data_type, 1000, false FROM virtual v WHERE v.entity = named
    ), computed(entity, field, label, renderer, required, optional, ordered, visible, category) AS (
        VALUES
            ('products','product_display','Product','product_info',ARRAY['title','thumbnail'],ARRAY['handle'],100,true,'computed'),
            ('products','variants_count','Variants','count',ARRAY['variants.id'],ARRAY[]::text[],400,true,'metric'),
            ('products','categories_display','Categories','badges',ARRAY['categories.name'],ARRAY[]::text[],850,false,'relationship'),
            ('products','sales_channels_display','Sales Channels','badges',ARRAY['sales_channels.name'],ARRAY[]::text[],300,true,'relationship'),
            ('customers','customer_name','Name','name',ARRAY['first_name','last_name'],ARRAY[]::text[],200,true,'computed'),
            ('orders','customer_display','Customer','name',ARRAY['customer.first_name','customer.last_name','customer.email'],ARRAY['customer.phone'],300,true,'relationship'),
            ('orders','shipping_address_display','Shipping Address','address',ARRAY['shipping_address.city','shipping_address.country_code'],ARRAY['shipping_address.address_1','shipping_address.province','shipping_address.postal_code'],850,false,'relationship'),
            ('orders','billing_address_display','Billing Address','address',ARRAY['billing_address.city','billing_address.country_code'],ARRAY['billing_address.address_1','billing_address.province','billing_address.postal_code'],850,false,'relationship'),
            ('orders','order_shipping_country_display','Country','country_code',ARRAY['shipping_address.country_code'],ARRAY[]::text[],800,true,'metadata'),
            ('groups','customers_count','Customers','count',ARRAY['customers.id'],ARRAY[]::text[],200,true,'metric'),
            ('pricelists','price_overrides','Price overrides','price_overrides_count',ARRAY[]::text[],ARRAY[]::text[],300,true,'metric'),
            ('regions','region_country_display','Countries','region_countries',ARRAY['countries.iso_2'],ARRAY[]::text[],200,true,'relationship'),
            ('regions','payment_providers_display','Payment providers','region_payment_providers',ARRAY['payment_providers.id'],ARRAY[]::text[],300,true,'relationship'),
            ('locations','location_address_display','Address','address',ARRAY['address.*'],ARRAY[]::text[],200,true,'relationship'),
            ('locations','location_country_display','Country','country_code',ARRAY['address.country_code'],ARRAY[]::text[],850,true,'metadata'),
            ('locations','shipping_fulfillment','Shipping','stock_location_shipping',ARRAY['fulfillment_sets.type'],ARRAY[]::text[],300,true,'metadata'),
            ('locations','pickup_fulfillment','Pickup','stock_location_pickup',ARRAY['fulfillment_sets.type'],ARRAY[]::text[],400,true,'metadata'),
            ('locations','location_sales_channels','Connected sales channels','stock_location_sales_channels',ARRAY['sales_channels.name'],ARRAY[]::text[],500,true,'relationship'),
            ('promotions','method','Method','promotion_method',ARRAY['is_automatic'],ARRAY[]::text[],200,true,'computed'),
            ('promotions','status_display','Status','status',ARRAY['status','campaign.starts_at','campaign.ends_at','campaign.budget.type','campaign.budget.limit','campaign.budget.used'],ARRAY[]::text[],300,true,'computed')
    ), defaults(entity, field, position) AS (
        VALUES ('orders','display_id',100), ('orders','created_at',200), ('orders','sales_channel.name',400),
               ('orders','payment_status',500), ('orders','fulfillment_status',600), ('orders','total',700),
               ('products','collection.title',200), ('products','status',500), ('customers','email',100),
               ('customers','has_account',300), ('customers','created_at',400), ('groups','name',100),
               ('groups','created_at',300), ('groups','updated_at',400), ('channels','name',100),
               ('channels','description',200), ('channels','is_disabled',300), ('regions','name',100),
               ('pricelists','title',100), ('pricelists','status',200), ('locations','name',100),
               ('users','email',100), ('users','first_name',200), ('users','last_name',300),
               ('api_keys','title',100), ('api_keys','redacted',200), ('api_keys','type',300),
               ('promotions','code',100), ('campaigns','name',100), ('campaigns','description',200)
    ), typed AS (
        SELECT f.*, d.position AS default_position,
               CASE
                   WHEN f.column_name ~ '(^id$|_id$|^handle$|^code$)' THEN 'identifier'
                   WHEN f.column_name ~ '_at$' THEN 'timestamp'
                   WHEN f.column_name = 'metadata' THEN 'metadata'
                   WHEN f.column_name ~ 'status$' THEN 'status'
                   WHEN f.data_type = 'currency' THEN 'currency'
                   ELSE f.data_type
               END AS semantic,
               CASE f.data_type
                   WHEN 'string' THEN '["eq","ne","contains","startsWith","endsWith","in","nin"]'::jsonb
                   WHEN 'number' THEN '["eq","ne","gt","gte","lt","lte","in","nin"]'::jsonb
                   WHEN 'boolean' THEN '["eq"]'::jsonb
                   WHEN 'date' THEN '["eq","ne","gt","gte","lt","lte"]'::jsonb
                   WHEN 'currency' THEN '["eq","ne","gt","gte","lt","lte"]'::jsonb
               END AS operators
        FROM fields f LEFT JOIN defaults d ON d.entity = named AND d.field = f.field
    ), offered AS (
        SELECT v.field, v.position, coalesce(v.default_position, CASE WHEN v.nested THEN 950 ELSE 900 END) AS sort_order,
               jsonb_build_object('id',v.field,'field',v.field,
                    'name',initcap(translate(v.field, '_.', '  ')),
                    'data_type',v.data_type,'semantic_type',v.semantic,'context','both',
                    'render_mode',CASE v.semantic WHEN 'identifier' THEN 'id' WHEN 'timestamp' THEN 'datetime'
                                           WHEN 'metadata' THEN 'json' ELSE v.semantic END,
                    'category',CASE WHEN v.nested THEN 'relationship' WHEN v.semantic = 'currency' THEN 'metric'
                                    WHEN v.semantic IN ('identifier','timestamp','status') THEN v.semantic ELSE 'field' END,
                    'default_visible',v.default_position IS NOT NULL, 'hideable',true,
                    'sortable',NOT v.nested AND v.operators IS NOT NULL,
                    'filter',CASE WHEN v.operators IS NULL THEN '{"enabled":false}'::jsonb
                             ELSE jsonb_build_object('enabled',true,'operators',v.operators) END) AS body
        FROM typed v
        UNION ALL
        SELECT c.field, 0, c.ordered,
               jsonb_build_object('id',c.field,'field',c.field,'name',c.label,'data_type','string',
                    'semantic_type','computed','context','display','render_mode',c.renderer,'category',c.category,
                    'default_visible',c.visible,'sortable',false,'hideable',true,'filter','{"enabled":false}'::jsonb,
                    'computed',jsonb_build_object('type',c.renderer,'required_fields',c.required,'optional_fields',c.optional))
        FROM computed c WHERE c.entity = named
    )
    SELECT coalesce(jsonb_agg(o.body || jsonb_build_object('default_order',o.sort_order,
                'source',jsonb_build_object('module','medusa','entity',named),'custom_label',l.id IS NOT NULL)
                || CASE WHEN l.id IS NULL THEN '{}'::jsonb ELSE jsonb_strip_nulls(
                    jsonb_build_object('name',l.label,'description',l.description,'label_id',l.id)) END
                ORDER BY o.sort_order,o.position,o.field), '[]'::jsonb)
    FROM offered o
    LEFT JOIN public.property_label l ON l.entity = shop.pricing_labels_scope(t) || named
        AND l.property = o.field AND l.deleted_at IS NULL
$$;

CREATE FUNCTION shop.native_view_record(c public.view_configuration) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT to_jsonb(c) - 'deleted_at'
        || jsonb_build_object('configuration', c.configuration - '_bloodline_tenant')
$$;

CREATE FUNCTION shop.native_view_keys(shape text[], listed jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN jsonb_typeof(listed) IS DISTINCT FROM 'array' THEN false
        WHEN jsonb_array_length(listed) NOT BETWEEN 1 AND 64 THEN false
        WHEN EXISTS (SELECT FROM jsonb_array_elements(listed) a WHERE jsonb_typeof(a) <> 'string') THEN false
        ELSE (SELECT count(DISTINCT a) = count(*) AND bool_and(a = ANY(shape)) FROM jsonb_array_elements_text(listed) a)
    END
$$;

CREATE FUNCTION shop.native_view_shape(shape text[], work jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE sorting jsonb := work->'sorting';
BEGIN
    IF jsonb_typeof(work) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF octet_length(work::text) > 4096
        OR work - ARRAY['visible_columns','column_order','column_widths','filters','sorting','search'] <> '{}'
        OR NOT shop.native_view_keys(shape, work->'visible_columns')
        OR NOT shop.native_view_keys(shape, work->'column_order')
    THEN PERFORM shop.reject(400); END IF;

    IF work ? 'column_widths' THEN
        IF jsonb_typeof(work->'column_widths') <> 'object' THEN PERFORM shop.reject(400); END IF;
        IF EXISTS (SELECT FROM jsonb_each(work->'column_widths')
                   WHERE key <> ALL(shape) OR jsonb_typeof(value) <> 'number' OR value::text !~ '^[1-9][0-9]{0,5}$')
        THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF work ? 'filters' THEN
        IF jsonb_typeof(work->'filters') <> 'object' OR octet_length((work->'filters')::text) > 1024
        THEN PERFORM shop.reject(400); END IF;
        IF EXISTS (SELECT FROM jsonb_object_keys(work->'filters') k WHERE k <> ALL(shape))
        THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF sorting IS NOT NULL AND sorting <> 'null' THEN
        IF jsonb_typeof(sorting) <> 'object' THEN PERFORM shop.reject(400); END IF;
        IF sorting - ARRAY['id','desc'] <> '{}'
            OR jsonb_typeof(sorting->'id') IS DISTINCT FROM 'string' OR sorting->>'id' <> ALL(shape)
            OR jsonb_typeof(sorting->'desc') IS DISTINCT FROM 'boolean'
        THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF work ? 'search' AND (jsonb_typeof(work->'search') <> 'string' OR octet_length(work->>'search') > 512)
    THEN PERFORM shop.reject(400); END IF;
END $$;

-- Tenant and entity delimiters are encoded together because subject IDs can repeat across tenants.
CREATE FUNCTION shop.native_view_preference_key(t text, named text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT 'bloodline.active_view:' || jsonb_build_array(t,named)::text
$$;

CREATE FUNCTION shop.native_view_preference(t text, who text, named text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT p.value #>> '{}' FROM public.user_preference p
    WHERE p.user_id = shop.pid(t,who) AND p.key = shop.native_view_preference_key(t,named) AND p.deleted_at IS NULL
$$;

CREATE FUNCTION shop.native_view_pick(t text, who text, named text, picked text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    preference text := shop.native_view_preference_key(t, named);
    holder text;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(preference, 0));
    IF picked IS NULL THEN
        UPDATE public.user_preference SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE user_id = shop.pid(t,who) AND key = preference AND deleted_at IS NULL;
        RETURN;
    END IF;
    SELECT c.user_id INTO holder FROM public.view_configuration c
    WHERE c.id = picked AND c.entity = named AND c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF holder IS NOT NULL AND holder <> who THEN PERFORM shop.reject(403); END IF;
    INSERT INTO public.user_preference (id,user_id,key,value)
    VALUES (shop.uid('upref_'),shop.pid(t,who),preference,to_jsonb(picked))
    ON CONFLICT (user_id,key) WHERE deleted_at IS NULL DO UPDATE
        SET value = EXCLUDED.value, updated_at = CURRENT_TIMESTAMP;
END $$;

CREATE FUNCTION shop.native_view_unpick(t text, named text, discarded text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM public.view_configuration c
               WHERE c.id = discarded AND c.entity = named AND c.configuration->>'_bloodline_tenant' = t
                 AND (c.deleted_at IS NOT NULL OR NOT c.is_system_default)) THEN
        UPDATE public.user_preference SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE key = shop.native_view_preference_key(t,named) AND value = to_jsonb(discarded) AND deleted_at IS NULL;
    END IF;
END $$;

REVOKE EXECUTE ON FUNCTION shop.native_view_preference(text,text,text),
    shop.native_view_pick(text,text,text,text), shop.native_view_unpick(text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shop.native_view_preference(text,text,text),
    shop.native_view_pick(text,text,text,text), shop.native_view_unpick(text,text,text) TO shop;

CREATE FUNCTION shop.api_viewconfig_entities(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    WITH saved AS (
        SELECT c.entity, count(*) AS total FROM public.view_configuration c
        WHERE c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL
        GROUP BY c.entity
    )
    SELECT jsonb_build_object('entities',jsonb_agg(jsonb_build_object(
               'name',m.entity,'plural_name',m.entity,'title',initcap(replace(m.entity,'_',' ')),
               'column_count',jsonb_array_length(shop.native_view_columns(t,m.entity)),
               'saved',coalesce(s.total,0)) ORDER BY m.entity),'count',count(*))
    FROM shop.native_view_models() m LEFT JOIN saved s USING (entity)
$$;

CREATE FUNCTION shop.api_viewconfig_columns(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('columns',shop.native_view_columns(t,shop.native_view_entity(rid)))
$$;

CREATE FUNCTION shop.api_viewconfig_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    room integer;
    skip integer;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['limit','offset'] <> '{}'
        OR (body ? 'limit' AND (jsonb_typeof(body->'limit') <> 'string' OR body->>'limit' !~ '^[0-9]{1,7}$'))
        OR (body ? 'offset' AND (jsonb_typeof(body->'offset') <> 'string' OR body->>'offset' !~ '^[0-9]{1,7}$'))
    THEN PERFORM shop.reject(400); END IF;
    room := coalesce((body->>'limit')::integer, 50);
    skip := coalesce((body->>'offset')::integer, 0);
    IF room > 100 OR skip > 10000 THEN PERFORM shop.reject(400); END IF;

    WITH visible AS (
        SELECT c FROM public.view_configuration c
        WHERE c.entity = named AND c.configuration->>'_bloodline_tenant' = t
          AND c.deleted_at IS NULL AND (c.is_system_default OR c.user_id = who)
    ), paged AS (
        SELECT v.c FROM visible v ORDER BY (v.c).created_at DESC, (v.c).id DESC LIMIT room OFFSET skip
    )
    SELECT jsonb_build_object('view_configurations',coalesce(jsonb_agg(shop.native_view_record(p.c)
                   ORDER BY (p.c).created_at DESC, (p.c).id DESC),'[]'::jsonb),
               'count',(SELECT count(*) FROM visible),'offset',skip,'limit',room)
    INTO result FROM paged p;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_viewconfig_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    found_view public.view_configuration;
BEGIN
    SELECT c.* INTO found_view FROM public.view_configuration c
    WHERE c.id = sub_id AND c.entity = named AND c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('view_configuration',shop.native_view_record(found_view));
END $$;

CREATE FUNCTION shop.api_viewconfig_active_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    picked text := shop.native_view_preference(t, who, named);
    standing boolean;
    found_view public.view_configuration;
BEGIN
    SELECT EXISTS (SELECT FROM public.view_configuration c
                   WHERE c.entity = named AND c.configuration->>'_bloodline_tenant' = t
                     AND c.deleted_at IS NULL AND c.is_system_default) INTO standing;
    SELECT c.* INTO found_view FROM public.view_configuration c
    WHERE c.entity = named AND c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL
      AND (c.is_system_default OR (c.id = picked AND c.user_id = who))
    ORDER BY (c.id IS NOT DISTINCT FROM picked) DESC, c.created_at DESC, c.id DESC LIMIT 1;
    RETURN jsonb_build_object(
        'view_configuration',CASE WHEN found_view.id IS NOT NULL THEN shop.native_view_record(found_view) END,
        'is_default_active',coalesce(found_view.is_system_default,true),
        'default_type',CASE WHEN standing THEN 'system' ELSE 'code' END);
END $$;

CREATE FUNCTION shop.native_view_save(t text, who text, rid text, target text, data jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    held public.view_configuration;
    saved public.view_configuration;
    shape text[];
    work jsonb;
    shared boolean;
    label text;
    actor text;
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF data - ARRAY['name','is_system_default','set_active','configuration'] <> '{}'
        OR (data ? 'name' AND (jsonb_typeof(data->'name') <> 'string'
            OR btrim(data->>'name') = '' OR octet_length(data->>'name') > 256))
        OR (data ? 'is_system_default' AND jsonb_typeof(data->'is_system_default') <> 'boolean')
        OR (data ? 'set_active' AND jsonb_typeof(data->'set_active') <> 'boolean')
        OR (data ? 'configuration' AND jsonb_typeof(data->'configuration') <> 'object')
    THEN PERFORM shop.reject(400); END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(shop.native_view_preference_key(t,named),0));
    IF target IS NOT NULL THEN
        SELECT c.* INTO held FROM public.view_configuration c
        WHERE c.id = target AND c.entity = named AND c.configuration->>'_bloodline_tenant' = t
          AND c.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF held.user_id IS NOT NULL AND held.user_id <> who THEN PERFORM shop.reject(403); END IF;
    END IF;

    work := coalesce(held.configuration - '_bloodline_tenant', '{}'::jsonb) || coalesce(data->'configuration','{}'::jsonb);
    shared := coalesce((data->>'is_system_default')::boolean, held.is_system_default, false);
    label := coalesce(btrim(data->>'name'), held.name);
    actor := CASE WHEN NOT shared THEN who END;
    IF NOT shared AND label IS NULL THEN PERFORM shop.reject(400); END IF;
    SELECT coalesce(array_agg(k->>'id'), '{}') INTO shape FROM jsonb_array_elements(shop.native_view_columns(t,named)) k;
    PERFORM shop.native_view_shape(shape,work);
    IF label IS NOT NULL AND EXISTS (SELECT FROM public.view_configuration c
        WHERE c.entity = named AND c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL
          AND c.user_id IS NOT DISTINCT FROM actor AND lower(c.name) = lower(label) AND c.id IS DISTINCT FROM target)
    THEN PERFORM shop.reject(409); END IF;

    -- Medusa has no tenant column on this model. Preserve the native fields and
    -- reserve one internal configuration member for ownership.
    work := work || jsonb_build_object('_bloodline_tenant',t);
    IF target IS NULL THEN
        INSERT INTO public.view_configuration (id,entity,name,user_id,is_system_default,configuration)
        VALUES (shop.uid('vcfg_'),named,label,actor,shared,work) RETURNING * INTO saved;
    ELSE
        UPDATE public.view_configuration c
        SET name = label, user_id = actor, is_system_default = shared, configuration = work, updated_at = CURRENT_TIMESTAMP
        WHERE c.id = target RETURNING c.* INTO saved;
        IF held.is_system_default AND NOT shared THEN PERFORM shop.native_view_unpick(t,named,target); END IF;
    END IF;
    IF (data->>'set_active')::boolean THEN PERFORM shop.native_view_pick(t,who,named,saved.id); END IF;
    RETURN jsonb_build_object('view_configuration',shop.native_view_record(saved));
END $$;

CREATE FUNCTION shop.api_viewconfig_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.native_view_save(t,who,rid,NULL,body)
$$;

CREATE FUNCTION shop.api_viewconfig_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.native_view_save(t,who,rid,sub_id,body)
$$;

CREATE FUNCTION shop.api_viewconfig_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    named text := shop.native_view_entity(rid);
    holder text;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(shop.native_view_preference_key(t,named),0));
    SELECT c.user_id INTO holder FROM public.view_configuration c
    WHERE c.id = sub_id AND c.entity = named AND c.configuration->>'_bloodline_tenant' = t AND c.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF holder IS NOT NULL AND holder <> who THEN PERFORM shop.reject(403); END IF;
    UPDATE public.view_configuration SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = sub_id;
    PERFORM shop.native_view_unpick(t,named,sub_id);
    RETURN jsonb_build_object('id',sub_id,'object','view_configuration','deleted',true);
END $$;

CREATE FUNCTION shop.api_viewconfig_active_set(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE named text := shop.native_view_entity(rid);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF NOT body ? 'view_configuration_id'
        OR body - 'view_configuration_id' <> '{}'
        OR jsonb_typeof(body->'view_configuration_id') NOT IN ('null','string')
        OR octet_length(body->>'view_configuration_id') > 64
    THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.native_view_pick(t,who,named,body->>'view_configuration_id');
    RETURN shop.api_viewconfig_active_get(t,who,named,'','',body);
END $$;

GRANT SELECT ON public.view_configuration TO shop;
GRANT INSERT (id,entity,name,user_id,is_system_default,configuration),
      UPDATE (name,user_id,is_system_default,configuration,updated_at,deleted_at) ON public.view_configuration TO shop;
