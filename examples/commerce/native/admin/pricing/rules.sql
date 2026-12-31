CREATE FUNCTION shop.pricing_rules_lane(child text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    child := replace(child, '-', '_');
    IF child NOT IN ('rules', 'target_rules', 'buy_rules') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN child;
END $$;

CREATE FUNCTION shop.pricing_rules_frame(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body - ARRAY['promotion_type', 'application_method_type', 'application_method_target_type'] <> '{}'::jsonb
       OR EXISTS (SELECT FROM jsonb_each(body) f
           WHERE jsonb_typeof(f.value) <> 'string' OR NOT CASE f.key
               WHEN 'promotion_type' THEN f.value #>> '{}' IN ('standard', 'buyget')
               WHEN 'application_method_type' THEN f.value #>> '{}' IN ('standard', 'fixed')
               WHEN 'application_method_target_type' THEN f.value #>> '{}' IN ('items', 'shipping-methods')
               ELSE false END) THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

CREATE FUNCTION shop.pricing_rules_attributes(lane text, target text)
RETURNS TABLE (attribute text, path text, label text, field_type text, operators text[], ordinal integer)
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT a.attribute, a.path, a.label,
        CASE WHEN a.attribute = 'currency_code' THEN 'select' ELSE 'multiselect' END,
        CASE WHEN a.attribute = 'currency_code' THEN ARRAY['eq'] ELSE ARRAY['in','eq','ne'] END,
        a.ordinal
    FROM (VALUES
        ('rules', 'customer_group', 'customer.groups.id', 'Customer Group', 1),
        ('rules', 'customer', 'customer.id', 'Customer', 2),
        ('rules', 'region', 'region.id', 'Region', 3),
        ('rules', 'country', 'shipping_address.country_code', 'Country', 4),
        ('rules', 'sales_channel', 'sales_channel_id', 'Sales Channel', 5),
        ('rules', 'currency_code', 'currency_code', 'Currency Code', 6),
        ('items', 'product', 'items.product.id', 'Product', 1),
        ('items', 'product_category', 'items.product.categories.id', 'Product Category', 2),
        ('items', 'product_collection', 'items.product.collection_id', 'Product Collection', 3),
        ('items', 'product_type', 'items.product.type_id', 'Product Type', 4),
        ('items', 'product_tag', 'items.product.tags.id', 'Product Tag', 5),
        ('shipping-methods', 'shipping_option_type', 'shipping_methods.shipping_option.shipping_option_type_id',
            'Shipping Option Type', 1)
    ) a(scope, attribute, path, label, ordinal)
    WHERE a.scope = CASE WHEN lane = 'rules' THEN 'rules'
                         WHEN target = 'shipping-methods' THEN 'shipping-methods'
                         ELSE 'items' END;
$$;

CREATE FUNCTION shop.pricing_rules_operator_label(op text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE op WHEN 'in' THEN 'In' WHEN 'eq' THEN 'Equals' WHEN 'ne' THEN 'Not In' ELSE op END;
$$;

CREATE FUNCTION shop.pricing_rules_external(t text, key text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN t <> 'demo' AND starts_with(key, t || ':')
        THEN substr(key, length(t) + 2) ELSE key END;
$$;

CREATE FUNCTION shop.pricing_rules_options(t text, attribute text)
RETURNS TABLE (value text, label text, native_value text)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT g.id, coalesce(g.metadata->>'label', g.name), g.id
    FROM public.customer_group g
    WHERE attribute = 'customer_group' AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
    UNION ALL
    SELECT coalesce(c.metadata->>'subject', shop.pricing_rules_external(t, c.id)),
        CASE WHEN nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), '') IS NOT NULL
             THEN c.email || ' (' || btrim(concat_ws(' ', c.first_name, c.last_name)) || ')' ELSE c.email END,
        c.id
    FROM public.customer c
    WHERE attribute = 'customer' AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND c.email IS NOT NULL
    UNION ALL
    SELECT coalesce(r.metadata->>'external_id', shop.pricing_rules_external(t, r.id)), r.name, r.id
    FROM public.region r
    WHERE attribute = 'region' AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    UNION ALL
    SELECT countries.code, countries.code, countries.code
    FROM (
        SELECT r.metadata->>'country' AS code FROM public.region r
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL AND r.metadata->>'country' IS NOT NULL
        UNION
        SELECT c.iso_2 FROM public.region_country c JOIN public.region r ON r.id = c.region_id
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL AND c.deleted_at IS NULL
    ) countries
    WHERE attribute = 'country'
    UNION ALL
    SELECT coalesce(c.metadata->>'external_id', shop.pricing_rules_external(t, c.id)), c.name, c.id
    FROM public.sales_channel c
    WHERE attribute = 'sales_channel' AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT code, code, code FROM shop.currency_codes(t) WHERE attribute = 'currency_code'
    UNION ALL
    SELECT coalesce(p.metadata->>'external_id', shop.pricing_rules_external(t, p.id)), p.title, p.id
    FROM public.product p
    WHERE attribute = 'product' AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_rules_external(t, c.id), c.name, c.id FROM public.product_category c
    WHERE attribute = 'product_category' AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_rules_external(t, c.id), c.title, c.id FROM public.product_collection c
    WHERE attribute = 'product_collection' AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_rules_external(t, y.id), y.value, y.id FROM public.product_type y
    WHERE attribute = 'product_type' AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_rules_external(t, g.id), g.value, g.id FROM public.product_tag g
    WHERE attribute = 'product_tag' AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_rules_external(t, s.id), s.label, s.id
    FROM public.shipping_option_type s
    WHERE attribute = 'shipping_option_type' AND s.deleted_at IS NULL
      AND CASE WHEN strpos(s.id, ':') = 0 THEN 'demo' ELSE split_part(s.id, ':', 1) END = t;
$$;

CREATE FUNCTION shop.pricing_rules_phrase(input text, max_bytes integer) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(octet_length(input) BETWEEN 1 AND max_bytes
        AND input !~ '^[[:space:]]|[[:space:]]$' AND input COLLATE "C" !~ '[[:cntrl:]]', false);
$$;

CREATE FUNCTION shop.api_promorules_attribute_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    lane text := shop.pricing_rules_lane(rid);
BEGIN
    PERFORM shop.pricing_rules_frame(body);
    RETURN (SELECT jsonb_build_object('attributes', coalesce(jsonb_agg(jsonb_build_object(
        'id', a.attribute, 'value', a.path, 'label', a.label, 'field_type', a.field_type,
        'required', a.attribute = 'currency_code' AND coalesce(body->>'application_method_type' = 'fixed', false),
        'operators', (SELECT jsonb_agg(jsonb_build_object('id', op, 'value', op,
            'label', shop.pricing_rules_operator_label(op)) ORDER BY pos)
            FROM unnest(a.operators) WITH ORDINALITY AS u(op, pos))
        ) ORDER BY a.ordinal), '[]'::jsonb))
        FROM shop.pricing_rules_attributes(lane, body->>'application_method_target_type') a);
END $$;

CREATE FUNCTION shop.api_promorules_value_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    lane text := shop.pricing_rules_lane(rid);
    target text := body->>'application_method_target_type';
    term text := body->>'q';
    sorter text := coalesce(body->>'order', 'name');
    page_limit integer;
    page_offset integer;
    exact jsonb := CASE jsonb_typeof(body->'value')
        WHEN 'string' THEN jsonb_build_array(body->'value') WHEN 'array' THEN body->'value' ELSE '[]'::jsonb END;
BEGIN
    IF body - ARRAY['q','value','limit','offset','order','application_method_target_type'] <> '{}'::jsonb
       OR sorter NOT IN ('name','-name')
       OR (target IS NOT NULL AND target NOT IN ('items','shipping-methods'))
       OR (body ? 'q' AND NOT shop.pricing_rules_phrase(term, 64))
       OR (body ? 'limit' AND coalesce(body->>'limit','') !~ '^[0-9]{1,7}$')
       OR (body ? 'offset' AND coalesce(body->>'offset','') !~ '^[0-9]{1,7}$')
       OR (body ? 'value' AND jsonb_array_length(exact) NOT BETWEEN 1 AND 12)
       OR EXISTS (SELECT FROM jsonb_array_elements(exact) v
                  WHERE jsonb_typeof(v) <> 'string' OR NOT shop.pricing_rules_phrase(v #>> '{}', 64))
       OR jsonb_array_length(exact) <> (SELECT count(DISTINCT v) FROM jsonb_array_elements(exact) v)
       OR NOT EXISTS (SELECT FROM shop.pricing_rules_attributes(lane, target) a WHERE a.attribute = sub_id) THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce((body->>'limit')::integer, 100);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset > 1000 THEN PERFORM shop.reject(400); END IF;

    RETURN (SELECT jsonb_build_object('values',
        coalesce(jsonb_agg(jsonb_build_object('value', o.value, 'label', o.label) ORDER BY o.seq), '[]'::jsonb),
        'count', coalesce(max(o.total), 0), 'limit', page_limit, 'offset', page_offset)
        FROM (
            SELECT v.value, v.label, count(*) OVER () AS total,
                row_number() OVER (ORDER BY
                    CASE WHEN sorter = 'name' THEN v.label END ASC,
                    CASE WHEN sorter = '-name' THEN v.label END DESC,
                    v.label, v.value) AS seq
            FROM shop.pricing_rules_options(t, sub_id) v
            WHERE (term IS NULL OR strpos(lower(concat_ws(' ', v.value, v.label)), lower(term)) > 0)
              AND (exact = '[]'::jsonb OR exact ? v.value)
            ORDER BY seq LIMIT page_limit OFFSET page_offset
        ) o);
END $$;

CREATE FUNCTION shop.pricing_rules_rows(promotion_id text, method_id text, lane text)
RETURNS SETOF public.promotion_rule LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT r.* FROM public.promotion_rule r
    JOIN (
        SELECT promotion_rule_id FROM public.promotion_promotion_rule p
          WHERE lane = 'rules' AND p.promotion_id = $1
        UNION ALL
        SELECT promotion_rule_id FROM public.application_method_target_rules m
          WHERE lane = 'target_rules' AND m.application_method_id = method_id
        UNION ALL
        SELECT promotion_rule_id FROM public.application_method_buy_rules m
          WHERE lane = 'buy_rules' AND m.application_method_id = method_id
    ) link ON link.promotion_rule_id = r.id
    WHERE r.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.pricing_rules_doc(t text, promotion text, lane text, rule public.promotion_rule)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', shop.pricing_rules_external(t, rule.id), 'promotion_id', promotion, 'rule_type', lane,
        'attribute', coalesce(a.attribute, rule.attribute), 'attribute_label', coalesce(a.label, rule.attribute),
        'operator', rule.operator, 'operator_label', shop.pricing_rules_operator_label(rule.operator),
        'description', rule.description, 'created_at', rule.created_at, 'updated_at', rule.updated_at,
        'values', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
                'value', coalesce(v.value, shop.pricing_rules_external(t, rv.value)),
                'label', coalesce(v.label, shop.pricing_rules_external(t, rv.value))) ORDER BY rv.created_at, rv.id)
            FROM public.promotion_rule_value rv
            LEFT JOIN LATERAL (
                SELECT o.value, o.label FROM shop.pricing_rules_options(t, a.attribute) o
                WHERE o.native_value = rv.value OR o.value = rv.value
                ORDER BY (o.native_value = rv.value) DESC, o.native_value LIMIT 1
            ) v ON true
            WHERE rv.promotion_rule_id = rule.id AND rv.deleted_at IS NULL
        ), '[]'::jsonb))
    FROM (SELECT 1) anchor
    LEFT JOIN LATERAL (
        SELECT attrs.attribute, attrs.label
        FROM (SELECT * FROM shop.pricing_rules_attributes(lane, 'items')
              UNION ALL SELECT * FROM shop.pricing_rules_attributes(lane, 'shipping-methods')
                        WHERE lane <> 'rules') attrs
        WHERE rule.attribute IN (attrs.attribute, attrs.path)
        LIMIT 1
    ) a ON true;
$$;

CREATE FUNCTION shop.api_promorules_list_rules(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    lane text := shop.pricing_rules_lane(sub_id);
    promotion public.promotion;
    external_id text;
    method_id text;
BEGIN
    IF rid COLLATE "C" !~ '^[A-Za-z0-9_-]{1,32}$' THEN PERFORM shop.reject(404); END IF;
    PERFORM shop.pricing_rules_frame(body);
    SELECT p.* INTO promotion FROM public.promotion p WHERE p.id = shop.pricing_promos_key(t, rid);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    external_id := shop.pricing_rules_external(t, promotion.id);
    SELECT m.id INTO method_id FROM public.promotion_application_method m
    WHERE m.promotion_id = promotion.id AND m.deleted_at IS NULL;

    RETURN (SELECT jsonb_build_object('rules', coalesce(jsonb_agg(
        shop.pricing_rules_doc(t, external_id, lane, r) ORDER BY r.created_at, r.id), '[]'::jsonb))
        FROM shop.pricing_rules_rows(promotion.id, method_id, lane) r);
END $$;

CREATE FUNCTION shop.pricing_rules_value_array(raw jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    values_json jsonb := CASE jsonb_typeof(raw) WHEN 'string' THEN jsonb_build_array(raw) ELSE raw END;
    entries text[];
BEGIN
    IF jsonb_typeof(values_json) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(values_json) NOT BETWEEN 1 AND 16 OR EXISTS (
        SELECT FROM jsonb_array_elements(values_json) v
        WHERE jsonb_typeof(v) <> 'string' OR NOT shop.pricing_rules_phrase(v #>> '{}', 64)
    ) THEN PERFORM shop.reject(400); END IF;
    SELECT array_agg(v ORDER BY pos) INTO entries
    FROM jsonb_array_elements_text(values_json) WITH ORDINALITY AS e(v, pos);
    IF cardinality(entries) <> (SELECT count(DISTINCT v) FROM unnest(entries) AS e(v)) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN entries;
END $$;

CREATE FUNCTION shop.pricing_rules_link_count(rule_id text) RETURNS bigint
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT (SELECT count(*) FROM public.promotion_promotion_rule l WHERE l.promotion_rule_id = rule_id)
         + (SELECT count(*) FROM public.application_method_target_rules l WHERE l.promotion_rule_id = rule_id)
         + (SELECT count(*) FROM public.application_method_buy_rules l WHERE l.promotion_rule_id = rule_id);
$$;

CREATE FUNCTION shop.pricing_rules_batch(t text, rid text, lane text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    frame jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    promotion public.promotion;
    method_id text;
    external_id text;
    target text := frame->>'application_method_target_type';
    operation text;
    item jsonb;
    item_id text;
    named text[] := ARRAY[]::text[];
    requested_attributes text[] := ARRAY[]::text[];
    attr record;
    custom boolean;
    existing public.promotion_rule;
    op text;
    value_ids text[];
    asked_values text[];
    rule_prefix text;
    sequence_number integer;
    created jsonb := '[]'::jsonb;
    updated jsonb := '[]'::jsonb;
    deleted jsonb := '[]'::jsonb;
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    IF rid COLLATE "C" !~ '^[A-Za-z0-9_-]{1,32}$' THEN PERFORM shop.reject(404); END IF;
    PERFORM shop.pricing_rules_frame(frame);
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
        OR body - ARRAY['create','update','delete'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    FOR operation, item IN SELECT key, value FROM jsonb_each(body) LOOP
        IF jsonb_typeof(item) <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(item) NOT BETWEEN 1 AND 8 THEN PERFORM shop.reject(400); END IF;
    END LOOP;

    SELECT p.* INTO promotion FROM public.promotion p
    WHERE p.id = shop.pricing_promos_key(t, rid) AND p.deleted_at IS NULL
      AND (p.id = shop.pid(t, rid) OR p.code = t || ':' || rid) FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF lane = 'buy_rules' AND promotion.type = 'standard'
       AND promotion.metadata#>>'{_bloodline,legacy_method}' = 'false' THEN RAISE SQLSTATE 'BC450'; END IF;
    external_id := shop.pricing_rules_external(t, promotion.id);
    SELECT m.id INTO method_id FROM public.promotion_application_method m
    WHERE m.promotion_id = promotion.id AND m.deleted_at IS NULL;
    IF lane <> 'rules' AND method_id IS NULL THEN PERFORM shop.reject(404); END IF;
    rule_prefix := shop.pid(t, 'pr_' || left(lane, 1) || external_id || '_');

    FOREACH operation IN ARRAY ARRAY['delete', 'update', 'create'] LOOP
        FOR item IN SELECT * FROM jsonb_array_elements(coalesce(body->operation, '[]'::jsonb)) LOOP
            IF operation = 'delete' THEN
                IF jsonb_typeof(item) <> 'string' THEN PERFORM shop.reject(400); END IF;
                item_id := item #>> '{}';
            ELSE
                IF jsonb_typeof(item) <> 'object'
                   OR item - (CASE WHEN operation = 'create' THEN ARRAY['attribute','operator','values','description']
                                   ELSE ARRAY['id','attribute','operator','values','description'] END) <> '{}'::jsonb
                   OR EXISTS (SELECT FROM jsonb_each(item) f WHERE f.key <> 'values' AND jsonb_typeof(f.value) <> 'string')
                   OR (item ? 'attribute' AND item->>'attribute' COLLATE "C" !~ '^[a-z][a-z_]{0,63}$')
                   OR (item ? 'description' AND NOT shop.pricing_rules_phrase(item->>'description', 512))
                   OR (operation = 'create' AND NOT item ?& ARRAY['attribute','operator']) THEN
                    PERFORM shop.reject(400);
                END IF;
                asked_values := shop.pricing_rules_value_array(item->'values');
                item_id := item->>'id';
            END IF;

            IF operation <> 'create' THEN
                IF item_id IS NULL OR item_id COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$' OR item_id = ANY(named) THEN
                    PERFORM shop.reject(400);
                END IF;
                named := array_append(named, item_id);
                SELECT r.* INTO existing FROM public.promotion_rule r
                WHERE r.id IN (item_id, shop.pid(t, item_id)) AND EXISTS (
                    SELECT FROM shop.pricing_rules_rows(promotion.id, method_id, lane) linked WHERE linked.id = r.id
                ) FOR UPDATE;
                IF NOT FOUND THEN
                    IF operation = 'update' THEN RAISE SQLSTATE 'BC451' USING MESSAGE = item_id; END IF;
                    PERFORM shop.reject(404);
                END IF;
                IF shop.pricing_rules_link_count(existing.id) <> 1 THEN PERFORM shop.reject(409); END IF;
            END IF;

            IF operation = 'delete' THEN
                -- The native foreign keys remove the lane link and value rows with the rule.
                DELETE FROM public.promotion_rule r WHERE r.id = existing.id;
                deleted := deleted || jsonb_build_array(item_id);
                CONTINUE;
            END IF;

            SELECT a.* INTO attr FROM shop.pricing_rules_attributes(lane, target) a
            WHERE CASE WHEN item ? 'attribute' THEN a.attribute = item->>'attribute'
                       ELSE existing.attribute IN (a.attribute, a.path) END;
            -- Custom attributes are stored as literal values, just as on
            -- promotion creation. The evaluator requires a recognized fact.
            custom := NOT FOUND AND promotion.metadata#>>'{_bloodline,legacy_method}' = 'false';
            IF custom THEN
                SELECT name AS attribute, name AS path, ARRAY['eq','ne','in','gte'] AS operators
                INTO attr FROM (SELECT coalesce(item->>'attribute',existing.attribute) AS name) a;
            END IF;
            op := coalesce(item->>'operator', existing.operator);
            IF attr.attribute IS NULL OR op IS NULL OR NOT op = ANY(attr.operators) OR EXISTS (
                SELECT FROM shop.pricing_rules_rows(promotion.id, method_id, lane) r
                WHERE r.attribute IN (attr.attribute, attr.path) AND (operation = 'create' OR r.id <> existing.id)
            ) OR (operation = 'create' AND attr.attribute = ANY(requested_attributes)) THEN
                PERFORM shop.reject(400);
            END IF;
            IF custom THEN
                value_ids := asked_values;
            ELSE
                SELECT array_agg(candidate.native_value ORDER BY requested.position) INTO value_ids
                FROM unnest(asked_values) WITH ORDINALITY AS requested(value, position)
                JOIN LATERAL (
                    SELECT o.native_value FROM shop.pricing_rules_options(t, attr.attribute) o
                    WHERE o.value = requested.value ORDER BY o.native_value LIMIT 1
                ) candidate ON true;
                IF coalesce(cardinality(value_ids), 0) <> cardinality(asked_values) THEN PERFORM shop.reject(404); END IF;
            END IF;

            IF operation = 'create' THEN
                requested_attributes := array_append(requested_attributes, attr.attribute);
                SELECT coalesce(max(substring(r.id FROM '[0-9]+$')::integer), 0) + 1 INTO sequence_number
                FROM shop.pricing_rules_rows(promotion.id, method_id, lane) r
                WHERE starts_with(r.id, rule_prefix) AND substr(r.id, length(rule_prefix) + 1) ~ '^[0-9]{1,7}$';

                INSERT INTO public.promotion_rule (id, attribute, operator, description)
                VALUES (rule_prefix || sequence_number, attr.path, op, coalesce(item->>'description', 'Rule on ' || attr.attribute))
                RETURNING * INTO existing;

                CASE lane
                    WHEN 'rules' THEN INSERT INTO public.promotion_promotion_rule VALUES (promotion.id, existing.id);
                    WHEN 'target_rules' THEN INSERT INTO public.application_method_target_rules VALUES (method_id, existing.id);
                    WHEN 'buy_rules' THEN INSERT INTO public.application_method_buy_rules VALUES (method_id, existing.id);
                END CASE;
            ELSE
                UPDATE public.promotion_rule r SET attribute = attr.path, operator = op,
                    description = coalesce(item->>'description', r.description), updated_at = CURRENT_TIMESTAMP
                WHERE r.id = existing.id RETURNING * INTO existing;
                DELETE FROM public.promotion_rule_value v WHERE v.promotion_rule_id = existing.id;
            END IF;

            INSERT INTO public.promotion_rule_value (id, promotion_rule_id, value)
            SELECT existing.id || '_v' || lpad(position::text, 2, '0'), existing.id, value
            FROM unnest(value_ids) WITH ORDINALITY AS v(value, position);
            IF operation = 'create' THEN
                created := created || jsonb_build_array(shop.pricing_rules_doc(t, external_id, lane, existing));
            ELSE
                updated := updated || jsonb_build_array(shop.pricing_rules_doc(t, external_id, lane, existing));
            END IF;
        END LOOP;
    END LOOP;
    RETURN jsonb_build_object('created', created, 'updated', updated, 'deleted',
        jsonb_build_object('ids', deleted, 'object', 'promotion-rule', 'deleted', true));
END $$;

CREATE FUNCTION shop.api_promorules_rules_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rules_batch(t, rid, 'rules', body);
$$;

CREATE FUNCTION shop.api_promorules_target_rules_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rules_batch(t, rid, 'target_rules', body);
$$;

CREATE FUNCTION shop.api_promorules_buy_rules_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rules_batch(t, rid, 'buy_rules', body);
$$;

GRANT SELECT (id, name, metadata, deleted_at) ON public.customer_group, public.sales_channel TO shop;
GRANT SELECT (id, label, deleted_at) ON public.shipping_option_type TO shop;
GRANT SELECT ON public.promotion, public.promotion_application_method TO shop;
GRANT UPDATE (updated_at) ON public.promotion TO shop;
GRANT SELECT, INSERT, DELETE ON public.promotion_rule, public.promotion_rule_value TO shop;
GRANT UPDATE (attribute, operator, description, updated_at) ON public.promotion_rule TO shop;
GRANT SELECT, INSERT ON public.promotion_promotion_rule, public.application_method_target_rules,
    public.application_method_buy_rules TO shop;

CREATE FUNCTION shop.pricing_rules_match(offer text, method text, lane text, target text, facts jsonb)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT NOT EXISTS (
        SELECT FROM shop.pricing_rules_rows(offer, method, lane) rule
        LEFT JOIN shop.pricing_rules_attributes(lane, target) attribute
            ON rule.attribute IN (attribute.attribute, attribute.path)
            OR (attribute.attribute = 'product' AND rule.attribute = 'items.product_id')
            OR (attribute.attribute = 'customer' AND rule.attribute = 'customer_id')
        CROSS JOIN LATERAL (
            SELECT count(*) AS count, coalesce(bool_or((facts->attribute.attribute) ? v.value), false) AS matched,
                coalesce(bool_or((facts->'guest_customer') ? v.value),false) AS guest_matched,
                bool_or(CASE WHEN v.value ~ '^[0-9]{1,18}([.][0-9]{1,6})?$'
                    THEN (facts->>'subtotal')::numeric >= v.value::numeric END) AS threshold_met
            FROM public.promotion_rule_value v
            WHERE v.promotion_rule_id = rule.id AND v.deleted_at IS NULL
        ) terms
        WHERE CASE WHEN lane = 'rules' AND rule.attribute = 'subtotal' AND rule.operator = 'gte'
            THEN terms.threshold_met IS NOT TRUE
            WHEN lane='rules' AND rule.attribute='customer_id' AND rule.operator IN ('eq','in')
                 AND facts ? 'guest_customer' THEN NOT terms.guest_matched
            ELSE (facts ? attribute.attribute AND terms.count > 0 AND rule.operator = ANY(attribute.operators) AND
              CASE rule.operator
                  WHEN 'eq' THEN terms.matched
                  WHEN 'in' THEN terms.matched
                  WHEN 'ne' THEN NOT terms.matched
                  ELSE false
              END) IS NOT TRUE END
    )
$$;

CREATE FUNCTION shop.pricing_item_facts(t text, p public.product)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'product', jsonb_build_array(p.id, p.metadata->>'external_id', shop.pricing_rules_external(t, p.id)),
        'product_category', coalesce((
            SELECT jsonb_agg(alias.id)
            FROM public.product_category_product link
            JOIN public.product_category c ON c.id = link.product_category_id
                AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
            CROSS JOIN LATERAL (VALUES (c.id), (shop.pricing_rules_external(t, c.id))) alias(id)
            WHERE link.product_id = p.id
        ), '[]'::jsonb),
        'product_collection', coalesce((
            SELECT jsonb_build_array(c.id, shop.pricing_rules_external(t, c.id))
            FROM public.product_collection c
            WHERE c.id = p.collection_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        ), '[]'::jsonb),
        'product_type', coalesce((
            SELECT jsonb_build_array(y.id, shop.pricing_rules_external(t, y.id))
            FROM public.product_type y
            WHERE y.id = p.type_id AND y.deleted_at IS NULL AND y.metadata->>'tenant' = t
        ), '[]'::jsonb),
        'product_tag', coalesce((
            SELECT jsonb_agg(alias.id)
            FROM public.product_tags link
            JOIN public.product_tag tag ON tag.id = link.product_tag_id
                AND tag.deleted_at IS NULL AND tag.metadata->>'tenant' = t
            CROSS JOIN LATERAL (VALUES (tag.id), (shop.pricing_rules_external(t, tag.id))) alias(id)
            WHERE link.product_id = p.id
        ), '[]'::jsonb))
$$;
