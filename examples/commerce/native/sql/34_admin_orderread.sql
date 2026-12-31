-- Query values arrive as data. Normalize and validate comparison operands once
-- so malformed filters return 400 even when the tenant has no matching orders.
CREATE FUNCTION shop.admin_order_bounds(body jsonb, member text, kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    op text;
    raw jsonb;
    value text;
    typed jsonb;
    values_json jsonb;
    filters jsonb := '{}'::jsonb;
BEGIN
    FOREACH op IN ARRAY ARRAY['eq','ne','in','nin','gt','gte','lt','lte','like','ilike','re'] LOOP
        raw := body -> (member || '[$' || op || ']');
        IF raw IS NULL THEN CONTINUE; END IF;
        IF body ? member OR (kind <> 'text' AND op IN ('like','ilike','re')) THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(raw) = 'string' THEN raw := jsonb_build_array(raw); END IF;
        IF jsonb_typeof(raw) IS DISTINCT FROM 'array'
           OR jsonb_array_length(raw) NOT BETWEEN 1 AND (CASE
               WHEN op IN ('eq','ne','in','nin') THEN 32 ELSE 1 END) THEN
            PERFORM shop.reject(400);
        END IF;

        values_json := '[]'::jsonb;
        FOR value IN SELECT jsonb_array_elements_text(raw) LOOP
            IF value IS NULL OR octet_length(value) NOT BETWEEN 1 AND 128 OR value ~ '[[:cntrl:]]' THEN
                PERFORM shop.reject(400);
            END IF;
            CASE kind
                WHEN 'time' THEN
                    IF value ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN value := value || 'T00:00:00Z'; END IF;
                    IF value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$'
                       OR NOT pg_input_is_valid(value, 'timestamp with time zone') THEN PERFORM shop.reject(400); END IF;
                    typed := to_jsonb(extract(epoch FROM value::timestamptz));
                WHEN 'money' THEN
                    IF value !~ '^[0-9]{1,15}(\.[0-9]{1,2})?$' THEN PERFORM shop.reject(400); END IF;
                    typed := to_jsonb(value::numeric);
                ELSE
                    IF op = 're' THEN PERFORM '' ~ value; END IF;
                    typed := to_jsonb(value);
            END CASE;
            values_json := values_json || jsonb_build_array(typed);
        END LOOP;
        filters := filters || jsonb_build_object(op, values_json);
    END LOOP;
    RETURN filters;
EXCEPTION WHEN invalid_regular_expression THEN
    PERFORM shop.reject(400);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.admin_order_matches(actual jsonb, bounds jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT NOT EXISTS (
        SELECT FROM jsonb_each(bounds) AS b(op, values_json)
        WHERE (CASE b.op
            WHEN 'eq' THEN b.values_json @> jsonb_build_array(actual)
            WHEN 'in' THEN b.values_json @> jsonb_build_array(actual)
            WHEN 'ne' THEN NOT (b.values_json @> jsonb_build_array(actual))
            WHEN 'nin' THEN NOT (b.values_json @> jsonb_build_array(actual))
            WHEN 'gt' THEN actual > b.values_json->0
            WHEN 'gte' THEN actual >= b.values_json->0
            WHEN 'lt' THEN actual < b.values_json->0
            WHEN 'lte' THEN actual <= b.values_json->0
            WHEN 'like' THEN (actual #>> '{}') LIKE (b.values_json->>0)
            WHEN 'ilike' THEN (actual #>> '{}') ILIKE (b.values_json->>0)
            WHEN 're' THEN (actual #>> '{}') ~ (b.values_json->>0)
        END) IS NOT TRUE
    );
$$;

CREATE FUNCTION shop.admin_order_fields(input text) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    allowed CONSTANT text[] := ARRAY['id','display_id','custom_display_id','status','version','summary',
        'total','metadata','locale','created_at','updated_at','region_id','customer_id','sales_channel_id',
        'deleted_at','canceled_at','email','currency_code','currency','payment','fulfillment_status',
        'subject','quote','items','lines','subtotal','discount_total','tax_total','shipping_total'];
    defaults CONSTANT text[] := ARRAY['id','display_id','custom_display_id','status','version','summary',
        'total','metadata','locale','created_at','updated_at','region_id','currency','currency_code','payment','fulfillment_status',
        'subject','quote','items','lines','subtotal','discount_total','tax_total','shipping_total'];
    item_fields CONSTANT text[] := ARRAY['items.id','items.product_id','items.title','items.quantity','items.unit_price',
        'items.variant_id','items.variant_title','items.variant_sku','items.metadata','items.detail','items.product_title','items.product_description','items.tax_lines',
        'shipping_address','billing_address','shipping_methods','shipping_methods.name','shipping_methods.shipping_option',
        'shipping_methods.tax_lines','customer','sales_channel','payment_status','payment_collections',
        'payment_collections.payment_sessions','payment_collections.payments'];
    picked text[] := ARRAY['id','status','version'];
    default_fields text[] := defaults;
    field text;
    name text;
    modifier text;
    exclusive boolean := false;
BEGIN
    IF input IS NULL THEN RETURN defaults; END IF;
    IF octet_length(input) NOT BETWEEN 1 AND 1024 OR cardinality(string_to_array(input, ',')) > 64 THEN
        PERFORM shop.reject(400);
    END IF;
    FOREACH field IN ARRAY string_to_array(input, ',') LOOP
        modifier := CASE WHEN right(field, 2) = '.*' THEN '*' ELSE left(field, 1) END;
        name := btrim(regexp_replace(regexp_replace(field, '^[+*-]', ''), '\.\*$', ''));
        IF NOT (name = ANY(allowed) OR name = ANY(item_fields)
            OR (split_part(name,'.',1) IN ('shipping_address','billing_address')
                AND name = split_part(name,'.',1) || '.' || split_part(name,'.',2)
                AND split_part(name,'.',2) IN ('id','company','first_name','last_name','address_1','address_2',
                    'city','country_code','province','postal_code','phone','created_at','updated_at'))) THEN PERFORM shop.reject(400); END IF;
        CASE modifier
            WHEN '-' THEN default_fields := array_remove(default_fields, name);
            WHEN '+', ' ', '*' THEN picked := array_append(picked, name);
            ELSE
                exclusive := true;
                picked := array_append(picked, name);
        END CASE;
    END LOOP;
    IF picked && ARRAY['shipping_methods.shipping_option','shipping_methods.tax_lines','shipping_methods.name'] THEN
        picked := array_append(picked,'shipping_methods');
    END IF;
    IF picked && ARRAY['payment_collections.payment_sessions','payment_collections.payments'] THEN
        picked := array_append(picked,'payment_collections');
    END IF;
    IF exclusive THEN RETURN picked; END IF;
    RETURN default_fields || picked;
END;
$$;

GRANT SELECT (id, shipping_method_id, tax_rate_id, code, rate, description, deleted_at)
    ON public.order_shipping_method_tax_line TO shop;

CREATE FUNCTION shop.order_shipping_view(placed public."order", expand_option boolean, expand_tax boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := placed.metadata->>'tenant';
    methods jsonb;
BEGIN
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id', m.id, 'name', coalesce(shop.cart_translation(t, 'shipping_option',
                shop.shipping_option_external(t, m.shipping_option_id), placed.locale) ->> 'name',
            placed.metadata#>>ARRAY['order_words','shipping_option',m.shipping_option_id,'name'],
            m.name), 'amount', trim_scale(m.amount * 100),
        'shipping_option_id', shop.shipping_option_external(t,m.shipping_option_id))
        || CASE WHEN expand_option THEN
            jsonb_build_object('shipping_option', CASE WHEN o.id IS NOT NULL THEN jsonb_build_object(
                'id', shop.shipping_option_external(t,o.id), 'name', o.name,
                'shipping_profile_id', shop.shipping_option_external(t,o.shipping_profile_id)) END)
            ELSE '{}' END
        || CASE WHEN expand_tax THEN
            jsonb_build_object('tax_lines', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'id', x.id, 'code', x.code, 'rate', x.rate, 'description',
                coalesce(placed.metadata#>>ARRAY['order_words','tax_rate',x.tax_rate_id,'name'],x.description))
                ORDER BY x.id),'[]') FROM public.order_shipping_method_tax_line x
                WHERE x.shipping_method_id = m.id AND x.deleted_at IS NULL))
            ELSE '{}' END ORDER BY s.id), '[]') INTO methods
    FROM public.order_shipping s
    JOIN public.order_shipping_method m ON m.id = s.shipping_method_id AND m.deleted_at IS NULL
    LEFT JOIN public.shipping_option o ON o.id = m.shipping_option_id AND o.deleted_at IS NULL
        AND o.metadata->>'tenant' = t
    WHERE s.order_id = placed.id AND s.version = placed.version AND s.deleted_at IS NULL
      AND s.return_id IS NULL AND s.claim_id IS NULL AND s.exchange_id IS NULL;
    RETURN methods;
END;
$$;

-- Expand only requested relationships after filtering and paging the tenant's orders.
CREATE FUNCTION shop.admin_order_relations(placed public."order", picked text[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := placed.metadata->>'tenant';
    doc jsonb := '{}';
    key text;
    address jsonb;
    methods jsonb;
    collections jsonb;
    payment_status text;
BEGIN
    FOREACH key IN ARRAY ARRAY['shipping_address','billing_address'] LOOP
        IF key = ANY(picked) OR EXISTS (SELECT FROM unnest(picked) f WHERE starts_with(f,key || '.')) THEN
            address := shop.orders_ops_address(CASE WHEN key = 'shipping_address'
                THEN placed.shipping_address_id ELSE placed.billing_address_id END);
            doc := doc || shop.owner_project(jsonb_build_object(key,address), picked, key);
        END IF;
    END LOOP;
    IF 'customer' = ANY(picked) THEN
        doc := doc || jsonb_build_object('customer', (SELECT jsonb_build_object(
            'id', coalesce(c.metadata->>'subject',c.metadata->>'external_id',c.id),
            'email', c.email, 'first_name', c.first_name, 'last_name', c.last_name)
            FROM public.customer c WHERE c.id = placed.customer_id AND c.deleted_at IS NULL
              AND c.metadata->>'tenant' = t));
    END IF;
    IF 'sales_channel' = ANY(picked) THEN
        doc := doc || jsonb_build_object('sales_channel', (SELECT jsonb_build_object(
            'id', coalesce(sc.metadata->>'external_id',sc.id), 'name',sc.name)
            FROM public.sales_channel sc WHERE sc.id = placed.sales_channel_id AND sc.deleted_at IS NULL
              AND sc.metadata->>'tenant' = t));
    END IF;
    IF 'shipping_methods' = ANY(picked) THEN
        methods := shop.order_shipping_view(placed, 'shipping_methods.shipping_option' = ANY(picked),
            'shipping_methods.tax_lines' = ANY(picked));
        doc := doc || jsonb_build_object('shipping_methods', methods);
    END IF;
    IF picked && ARRAY['payment_collections','payment_status'] THEN
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'status', p.status,
            'amount', trim_scale(p.amount * 100), 'currency_code', p.currency_code)
            || CASE WHEN 'payment_collections.payment_sessions' = ANY(picked) THEN
                jsonb_build_object('payment_sessions', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                    'id', ps.id, 'provider_id', ps.provider_id, 'status', ps.status) ORDER BY ps.id),'[]')
                    FROM public.payment_session ps WHERE ps.payment_collection_id = p.id AND ps.deleted_at IS NULL))
                ELSE '{}' END
            || CASE WHEN 'payment_collections.payments' = ANY(picked) THEN
                jsonb_build_object('payments', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                    'id', pay.id, 'provider_id', pay.provider_id, 'amount', trim_scale(pay.amount * 100))
                    ORDER BY pay.id),'[]') FROM public.payment pay
                    WHERE pay.payment_collection_id = p.id AND pay.deleted_at IS NULL))
                ELSE '{}' END ORDER BY p.id),'[]'),
            CASE WHEN count(*) = 0 THEN 'not_paid'
                WHEN sum(p.refunded_amount) > 0 THEN CASE WHEN sum(p.refunded_amount) >= sum(p.captured_amount)
                    THEN 'refunded' ELSE 'partially_refunded' END
                WHEN sum(p.captured_amount) > 0 THEN CASE WHEN sum(p.captured_amount) >=
                    coalesce((placed.metadata#>>'{quote,total}')::numeric / 100, sum(p.amount))
                    THEN 'captured' ELSE 'partially_captured' END
                WHEN bool_and(p.status = 'canceled') THEN 'canceled'
                ELSE shop.order_payment(placed) END
        INTO collections, payment_status
        FROM public.order_payment_collection link
        JOIN public.payment_collection p ON p.id = link.payment_collection_id AND p.deleted_at IS NULL
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL AND p.metadata->>'tenant' = t;
        IF 'payment_status' = ANY(picked) THEN doc := doc || jsonb_build_object('payment_status',payment_status); END IF;
        IF 'payment_collections' = ANY(picked) THEN doc := doc || jsonb_build_object('payment_collections',collections); END IF;
    END IF;
    RETURN doc;
END;
$$;


-- Order summaries are stored in major units. The Admin list, detail and
-- comparison operators all expose the checkout amount in minor units.
CREATE FUNCTION shop.admin_order_summary(totals jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_object_agg(field.name,field.amount)
    FROM jsonb_each(totals) pair
    CROSS JOIN LATERAL (SELECT trim_scale(pair.value::numeric * 100) AS minor) money
    CROSS JOIN LATERAL (VALUES (pair.key,to_jsonb(money.minor)),
        ('raw_' || pair.key, shop.raw(money.minor))) field(name,amount)
    WHERE jsonb_typeof(pair.value) = 'number' AND NOT starts_with(pair.key,'raw_');
$$;

CREATE FUNCTION shop.admin_order_list(t text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    limit_text text := coalesce(body->>'limit', '15');
    offset_text text := coalesce(body->>'offset', '0');
    ordering text := coalesce(body->>'order', 'id');
    sort_field text := ltrim(ordering, '-');
    descending boolean := starts_with(ordering, '-');
    term text := btrim(body->>'q');
    picked text[] := shop.admin_order_fields(body->>'fields');
    text_shape CONSTANT text := '^[A-Za-z0-9_.:@+-]{1,128}$';
    ids text[] := shop.owner_filter(body, 'id', text_shape);
    statuses text[] := shop.owner_filter(body, 'status', text_shape);
    channels text[] := shop.owner_filter(body, 'sales_channel_id', text_shape);
    regions text[] := shop.owner_filter(body, 'region_id', text_shape);
    customers text[] := shop.owner_filter(body, 'customer_id', text_shape);
    id_bounds jsonb := shop.admin_order_bounds(body, 'id', 'text');
    status_bounds jsonb := shop.admin_order_bounds(body, 'status', 'text');
    created_bounds jsonb := shop.admin_order_bounds(body, 'created_at', 'time');
    updated_bounds jsonb := shop.admin_order_bounds(body, 'updated_at', 'time');
    total_bounds jsonb := shop.admin_order_bounds(body, 'total', 'money');
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF limit_text !~ '^[0-9]{1,7}$' OR offset_text !~ '^[0-9]{1,7}$'
       OR ordering NOT IN (sort_field, '-' || sort_field)
       OR sort_field NOT IN ('id','created_at','updated_at','display_id','custom_display_id','status','email','total','version')
       OR octet_length(term) > 128 OR term ~ '[[:cntrl:]]'
       OR (body ? 'with_deleted' AND body->>'with_deleted' NOT IN ('true','false')) THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := limit_text::integer;
    page_offset := offset_text::integer;
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;

    WITH matches AS (
        SELECT o AS entry, o.id, summary.totals, visible.channel, visible.customer, visible.amount,
            CASE sort_field
                WHEN 'created_at' THEN to_jsonb(extract(epoch FROM o.created_at))
                WHEN 'updated_at' THEN to_jsonb(extract(epoch FROM o.updated_at))
                WHEN 'display_id' THEN to_jsonb(o.display_id)
                WHEN 'custom_display_id' THEN to_jsonb(o.custom_display_id)
                WHEN 'status' THEN to_jsonb(o.status::text)
                WHEN 'email' THEN to_jsonb(o.email)
                WHEN 'total' THEN to_jsonb(visible.amount)
                WHEN 'version' THEN to_jsonb(o.version)
                ELSE to_jsonb(o.id)
            END AS sort_value
        FROM public."order" o
        LEFT JOIN public.region r ON r.id = o.region_id AND r.deleted_at IS NULL
        LEFT JOIN public.sales_channel sc ON sc.id = o.sales_channel_id AND sc.deleted_at IS NULL
        LEFT JOIN public.customer c ON c.id = o.customer_id AND c.deleted_at IS NULL
            AND c.metadata->>'tenant' = t
        LEFT JOIN LATERAL (
            SELECT s.totals FROM public.order_summary s
            WHERE s.order_id = o.id AND s.version = o.version AND s.deleted_at IS NULL
            ORDER BY s.id LIMIT 1
        ) summary ON true
        CROSS JOIN LATERAL (
            SELECT coalesce(sc.metadata->>'external_id', o.sales_channel_id) AS channel,
                o.customer_id AS customer,
                coalesce(r.metadata->>'external_id', o.region_id) AS region,
                coalesce((summary.totals->>'current_order_total')::numeric * 100,
                    (o.metadata #>> '{quote,total}')::numeric, 0) AS amount
        ) visible
        WHERE o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
          AND (cardinality(ids) = 0 OR o.id = ANY(ids))
          AND (cardinality(statuses) = 0 OR o.status::text = ANY(statuses) OR o.metadata->>'status' = ANY(statuses))
          AND (cardinality(channels) = 0 OR visible.channel = ANY(channels) OR o.sales_channel_id = ANY(channels))
          AND (cardinality(regions) = 0 OR visible.region = ANY(regions) OR o.region_id = ANY(regions))
          AND (cardinality(customers) = 0 OR visible.customer = ANY(customers) OR o.customer_id = ANY(customers))
          AND shop.admin_order_matches(to_jsonb(o.id), id_bounds)
          AND shop.admin_order_matches(to_jsonb(o.status::text), status_bounds)
          AND shop.admin_order_matches(to_jsonb(extract(epoch FROM o.created_at)), created_bounds)
          AND shop.admin_order_matches(to_jsonb(extract(epoch FROM o.updated_at)), updated_bounds)
          AND shop.admin_order_matches(to_jsonb(visible.amount), total_bounds)
          AND (coalesce(term, '') = '' OR NOT EXISTS (
            SELECT FROM regexp_split_to_table(term, '[[:space:]]+') AS token(value)
            CROSS JOIN LATERAL (SELECT '%' || token.value || '%' AS pattern,
                token.value ~ '^[0-9]+$' AS amount_of_digits) search
            -- display_id comes from one shared sequence, so a numeric term has to
            -- name it exactly; substring matches would return other orders' ids.
            WHERE (o.id ILIKE search.pattern
                OR o.display_id::text = CASE WHEN search.amount_of_digits THEN token.value END
                OR (NOT search.amount_of_digits AND o.display_id::text ILIKE search.pattern)
                OR o.custom_display_id ILIKE search.pattern OR o.email ILIKE search.pattern OR EXISTS (
                    SELECT FROM public.order_address a
                    WHERE a.id IN (o.shipping_address_id, o.billing_address_id) AND a.deleted_at IS NULL
                      AND EXISTS (
                          SELECT FROM unnest(ARRAY[a.company,a.first_name,a.last_name,a.address_1,a.address_2,
                              a.city,a.province,a.postal_code,a.phone]) AS field(value)
                          WHERE field.value ILIKE search.pattern
                      )
                )) IS NOT TRUE
          ))
    ), page AS (
        SELECT m.* FROM matches m
        ORDER BY CASE WHEN NOT descending THEN m.sort_value END,
                 CASE WHEN descending THEN m.sort_value END DESC NULLS LAST, m.id
        LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('orders', coalesce(jsonb_agg(
        shop.owner_project(shop.order_document(p.entry, true) || jsonb_build_object(
            'display_id', (p.entry).display_id, 'custom_display_id', (p.entry).custom_display_id,
            'summary', shop.admin_order_summary(p.totals), 'version', (p.entry).version,
            'total', trim_scale(p.amount), 'email', (p.entry).email, 'locale', (p.entry).locale,
            'currency_code', (p.entry).currency_code, 'metadata', coalesce((p.entry).metadata->'admin_metadata', '{}'::jsonb),
            'sales_channel_id', p.channel, 'customer_id', p.customer,
            'created_at', (p.entry).created_at, 'updated_at', (p.entry).updated_at,
            'deleted_at', (p.entry).deleted_at, 'canceled_at', (p.entry).canceled_at
        ), picked, 'items') || shop.admin_order_relations(p.entry, picked) ORDER BY CASE WHEN NOT descending THEN p.sort_value END,
           CASE WHEN descending THEN p.sort_value END DESC NULLS LAST, p.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page p;
    RETURN result;
END;
$$;
