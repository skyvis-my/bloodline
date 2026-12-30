
SET search_path = market, pg_catalog;

CREATE TABLE market.promotion_rule_attributes (
    rule_type     text   NOT NULL CHECK (rule_type IN ('rules', 'target_rules', 'buy_rules')),
    target_type   text   NOT NULL CHECK (target_type IN ('', 'items', 'shipping-methods')),
    attribute     text   NOT NULL,
    path          text   NOT NULL,
    label         text   NOT NULL,
    field_type    text   NOT NULL CHECK (field_type IN ('multiselect', 'select')),
    required      boolean NOT NULL DEFAULT false,
    required_when text   CHECK (required_when IS NULL OR required_when = 'fixed'),
    operators     jsonb  NOT NULL,
    source        text   NOT NULL,
    ordinal       bigint NOT NULL,
    PRIMARY KEY (rule_type, attribute),
    UNIQUE (rule_type, target_type, attribute),
    UNIQUE (rule_type, target_type, ordinal),
    CHECK ((rule_type = 'rules') = (target_type = '')),
    CHECK (attribute ~ '^[a-z][a-z_]{0,63}$' COLLATE "C"),
    CHECK (octet_length(path) BETWEEN 1 AND 128 AND octet_length(label) BETWEEN 1 AND 128),
    CHECK (jsonb_typeof(operators) = 'array' AND jsonb_array_length(operators) BETWEEN 1 AND 3),
    CHECK (source IN ('groups', 'customers', 'regions', 'countries', 'channels', 'currencies', 'products',
        'categories', 'collections', 'types', 'tags', 'shipping_types'))
);

INSERT INTO market.promotion_rule_attributes
    (rule_type, target_type, attribute, path, label, field_type, required, required_when, operators, source,
     ordinal) VALUES
    ('rules', '', 'customer_group', 'customer.groups.id', 'Customer Group', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'groups', 1),
    ('rules', '', 'customer', 'customer.id', 'Customer', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'customers', 2),
    ('rules', '', 'region', 'region.id', 'Region', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'regions', 3),
    ('rules', '', 'country', 'shipping_address.country_code', 'Country', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'countries', 4),
    ('rules', '', 'sales_channel', 'sales_channel_id', 'Sales Channel', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'channels', 5),
    ('rules', '', 'currency_code', 'currency_code', 'Currency Code', 'select', false, 'fixed',
     '[{"id":"eq","value":"eq","label":"Equals"}]'::jsonb, 'currencies', 6),
    ('target_rules', 'items', 'product', 'items.product.id', 'Product', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'products', 1),
    ('target_rules', 'items', 'product_category', 'items.product.categories.id', 'Product Category',
     'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'categories', 2),
    ('target_rules', 'items', 'product_collection', 'items.product.collection_id', 'Product Collection',
     'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'collections', 3),
    ('target_rules', 'items', 'product_type', 'items.product.type_id', 'Product Type', 'multiselect', false,
     NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'types', 4),
    ('target_rules', 'items', 'product_tag', 'items.product.tags.id', 'Product Tag', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'tags', 5),
    ('target_rules', 'shipping-methods', 'shipping_option_type',
     'shipping_methods.shipping_option.shipping_option_type_id', 'Shipping Option Type', 'multiselect', false,
     NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'shipping_types', 1),
    ('buy_rules', 'items', 'product', 'items.product.id', 'Product', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'products', 1),
    ('buy_rules', 'items', 'product_category', 'items.product.categories.id', 'Product Category',
     'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'categories', 2),
    ('buy_rules', 'items', 'product_collection', 'items.product.collection_id', 'Product Collection',
     'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'collections', 3),
    ('buy_rules', 'items', 'product_type', 'items.product.type_id', 'Product Type', 'multiselect', false,
     NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'types', 4),
    ('buy_rules', 'items', 'product_tag', 'items.product.tags.id', 'Product Tag', 'multiselect', false, NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'tags', 5),
    ('buy_rules', 'shipping-methods', 'shipping_option_type',
     'shipping_methods.shipping_option.shipping_option_type_id', 'Shipping Option Type', 'multiselect', false,
     NULL,
     '[{"id":"in","value":"in","label":"In"},{"id":"eq","value":"eq","label":"Equals"},
       {"id":"ne","value":"ne","label":"Not In"}]'::jsonb, 'shipping_types', 1);

CREATE TABLE market.promotion_rules (
    tenant        text   NOT NULL,
    id            text   NOT NULL,
    promotion_id  text   NOT NULL,
    rule_type     text   NOT NULL,
    attribute     text   NOT NULL,
    operator      text   NOT NULL CHECK (operator IN ('in', 'eq', 'ne')),
    description   text   NOT NULL CHECK (btrim(description) <> '' AND octet_length(description) <= 512),
    rule_values   jsonb  NOT NULL CHECK (jsonb_typeof(rule_values) = 'array'
                                         AND jsonb_array_length(rule_values) BETWEEN 1 AND 32),
    seq           bigint NOT NULL CHECK (seq > 0),
    created_at    timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, promotion_id, rule_type, attribute),
    UNIQUE (tenant, promotion_id, rule_type, seq),
    FOREIGN KEY (tenant, promotion_id) REFERENCES market.price_rules(tenant, id) ON DELETE CASCADE,
    FOREIGN KEY (rule_type, attribute) REFERENCES market.promotion_rule_attributes(rule_type, attribute),
    CHECK (id ~ '^pr_[a-z][A-Za-z0-9_-]{0,60}$' COLLATE "C")
);

CREATE INDEX promotion_rules_lane_idx ON market.promotion_rules (tenant, promotion_id, rule_type, seq);

CREATE FUNCTION market.rule_options(t text, wanted text)
RETURNS TABLE (value text, label text) LANGUAGE sql STABLE AS $$
    SELECT g.id, g.name FROM market.groups g
      WHERE g.tenant = t AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'groups')
    UNION ALL
    SELECT c.subject,
        CASE WHEN btrim(concat_ws(' ', c.first_name, c.last_name)) = '' THEN c.email
             ELSE c.email || ' (' || btrim(concat_ws(' ', c.first_name, c.last_name)) || ')' END
      FROM market.customers c
      WHERE c.tenant = t AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes a
            WHERE a.attribute = wanted AND a.source = 'customers')
    UNION ALL
    SELECT r.id, r.name FROM market.regions r
      WHERE r.tenant = t AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'regions')
    UNION ALL
    SELECT d.country, d.country FROM (SELECT DISTINCT country FROM market.regions WHERE tenant = t AND country IS NOT NULL) d
      WHERE EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'countries')
    UNION ALL
    SELECT h.id, h.name FROM market.channels h
      WHERE h.tenant = t AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'channels')
    UNION ALL
    SELECT u.currency, u.currency FROM (SELECT DISTINCT currency FROM market.stores WHERE tenant = t) u
      WHERE EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'currencies')
    UNION ALL
    SELECT p.id, p.title FROM market.products p
      WHERE p.tenant = t AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'products')
    UNION ALL
    SELECT x.id, x.name FROM market.taxonomy x
      WHERE x.tenant = t AND x.kind = 'category' AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'categories')
    UNION ALL
    SELECT y.id, y.name FROM market.taxonomy y
      WHERE y.tenant = t AND y.kind = 'collection' AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'collections')
    UNION ALL
    SELECT z.id, z.name FROM market.taxonomy z
      WHERE z.tenant = t AND z.kind = 'type' AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'types')
    UNION ALL
    SELECT w.id, w.name FROM market.taxonomy w
      WHERE w.tenant = t AND w.kind = 'tag' AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'tags')
    UNION ALL
    SELECT s.id, s.name FROM market.shippingtypes s
      WHERE s.tenant = t AND EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.attribute = wanted AND c.source = 'shipping_types')
$$;

CREATE FUNCTION market.promotion_rule_doc(t text, rid text)
RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT json_build_object('id', p.id, 'promotion_id', p.promotion_id, 'rule_type', p.rule_type,
        'attribute', p.attribute, 'attribute_label', a.label,
        'operator', p.operator,
        'operator_label', CASE p.operator WHEN 'in' THEN 'In' WHEN 'eq' THEN 'Equals' ELSE 'Not In' END,
        'description', p.description, 'created_at', p.created_at, 'updated_at', p.updated_at,
        'values', COALESCE((SELECT json_agg(json_build_object('value', e.value,
                    'label', COALESCE((SELECT o.label FROM market.rule_options(t, p.attribute) o
                                        WHERE o.value = e.value LIMIT 1), e.value))
                ORDER BY e.n)
            FROM jsonb_array_elements_text(p.rule_values) WITH ORDINALITY AS e(value, n)), '[]'::json))
    FROM market.promotion_rules p
    JOIN market.promotion_rule_attributes a ON a.rule_type = p.rule_type AND a.attribute = p.attribute
    WHERE p.tenant = t AND p.id = rid
$$;

CREATE FUNCTION market.promotion_rule_entry(t text, lane text, scope text, item jsonb, complete boolean)
RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
    listed jsonb := item->'values';
    attr text := COALESCE(item->>'attribute', (SELECT p.attribute FROM market.promotion_rules p
            WHERE p.tenant = t AND p.id = item->>'id'));
BEGIN
    IF jsonb_typeof(item) <> 'object' THEN RETURN 'invalid'; END IF;
    IF NOT EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.rule_type = lane AND c.target_type = scope AND c.attribute = attr) THEN
        RETURN 'invalid';
    END IF;
    IF listed IS NOT NULL AND (jsonb_typeof(listed) <> 'array'
            OR jsonb_array_length(listed) NOT BETWEEN 1 AND 32) THEN
        RETURN 'invalid';
    END IF;
    IF item ? 'description' AND (jsonb_typeof(item->'description') <> 'string'
            OR btrim(item->>'description') = '' OR octet_length(item->>'description') > 512) THEN
        RETURN 'invalid';
    END IF;
    IF complete AND (listed IS NULL OR NOT item ? 'operator') THEN RETURN 'invalid'; END IF;
    IF item ? 'operator' AND NOT EXISTS (SELECT 1 FROM market.promotion_rule_attributes c
            WHERE c.rule_type = lane AND c.attribute = attr
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(c.operators) o
                    WHERE o->>'id' = item->>'operator')) THEN
        RETURN 'invalid';
    END IF;
    IF listed IS NOT NULL AND EXISTS (SELECT FROM jsonb_array_elements_text(listed) e
            WHERE NOT EXISTS (SELECT 1 FROM market.rule_options(t, attr) o
                    WHERE o.value = e)) THEN
        RETURN 'missing';
    END IF;
    RETURN 'ok';
END $$;

CREATE FUNCTION market.promotion_rule_batch(t text, promotion text, lane text, scope text, data jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    field text;
    item jsonb;
    rid text;
    attr text;
    tag text;
    base bigint;
    step bigint := 0;
    verdict text;
    named text[] := '{}';
    reply jsonb := '{"created":[],"updated":[],"deleted":[]}'::jsonb;
    invalid CONSTANT jsonb := '"invalid"';
    missing CONSTANT jsonb := '"missing"';
    conflict CONSTANT jsonb := '"conflict"';
BEGIN
    IF lane = 'rules' THEN
        scope := ''::text;
        tag := 'r';
    ELSIF lane = 'target_rules' THEN
        tag := 't';
    ELSIF lane = 'buy_rules' THEN
        tag := 'b';
    ELSE RETURN invalid;
    END IF;
    IF lane='rules' THEN scope := ''; ELSIF scope IS DISTINCT FROM 'shipping-methods' THEN scope := 'items'; END IF;
    IF jsonb_typeof(data) <> 'object' OR data - ARRAY['create', 'update', 'delete'] <> '{}' THEN
        RETURN invalid;
    END IF;
    IF NOT (data ? 'create' OR data ? 'update' OR data ? 'delete') THEN RETURN invalid; END IF;
    FOREACH field IN ARRAY ARRAY['create', 'update', 'delete'] LOOP
        IF jsonb_typeof(COALESCE(data->field, '[]'::jsonb)) <> 'array' THEN RETURN invalid; END IF;
        IF jsonb_array_length(COALESCE(data->field, '[]'::jsonb)) > 16 THEN RETURN invalid; END IF;
    END LOOP;
    PERFORM 1 FROM market.price_rules WHERE tenant = t AND id = promotion FOR UPDATE;
    IF NOT FOUND THEN RETURN missing; END IF;

    FOREACH field IN ARRAY ARRAY['delete', 'update'] LOOP
        FOR item IN SELECT * FROM jsonb_array_elements(COALESCE(data->field, '[]'::jsonb)) LOOP
            rid := CASE WHEN field = 'delete' THEN item#>>'{}' ELSE item->>'id' END;
            IF rid IS NULL OR rid = ANY(named) THEN RETURN invalid; END IF;
            named := array_append(named, rid);
            IF NOT EXISTS (SELECT 1 FROM market.promotion_rules
                    WHERE tenant = t AND id = rid AND promotion_id = promotion AND rule_type = lane) THEN
                RETURN missing;
            END IF;
        END LOOP;
    END LOOP;

    FOREACH rid IN ARRAY ARRAY(SELECT jsonb_array_elements_text(COALESCE(data->'delete', '[]'::jsonb))) LOOP
        DELETE FROM market.promotion_rules WHERE tenant = t AND id = rid;
        IF NOT FOUND THEN RETURN missing; END IF;
        reply := jsonb_set(reply, '{deleted}', reply->'deleted' || to_jsonb(rid));
    END LOOP;

    base := COALESCE((SELECT max(seq) FROM market.promotion_rules
            WHERE tenant = t AND promotion_id = promotion AND rule_type = lane), 0);

    FOR item IN SELECT * FROM jsonb_array_elements(COALESCE(data->'update', '[]'::jsonb)) LOOP
        verdict := market.promotion_rule_entry(t, lane, scope, item, false);
        IF verdict = 'invalid' THEN RETURN invalid;
        ELSIF verdict = 'missing' THEN RETURN missing; END IF;
        rid := item->>'id';
        IF item ? 'attribute' AND EXISTS (SELECT 1 FROM market.promotion_rules o
                WHERE o.tenant = t AND o.promotion_id = promotion AND o.rule_type = lane
                  AND o.attribute = item->>'attribute' AND o.id <> rid) THEN
            RETURN invalid;
        END IF;
        UPDATE market.promotion_rules SET
            attribute = COALESCE(item->>'attribute', attribute),
            operator = COALESCE(item->>'operator', operator),
            rule_values = COALESCE(item->'values', rule_values),
            description = COALESCE(NULLIF(item->>'description', ''), description),
            updated_at = CURRENT_TIMESTAMP
            WHERE tenant = t AND id = rid;
        IF NOT FOUND THEN RETURN missing; END IF;
        reply := jsonb_set(reply, '{updated}', reply->'updated' || market.promotion_rule_doc(t, rid));
    END LOOP;

    FOR item IN SELECT * FROM jsonb_array_elements(COALESCE(data->'create', '[]'::jsonb)) LOOP
        verdict := market.promotion_rule_entry(t, lane, scope, item, true);
        IF verdict = 'invalid' THEN RETURN invalid;
        ELSIF verdict = 'missing' THEN RETURN missing; END IF;
        attr := item->>'attribute';
        IF EXISTS (SELECT 1 FROM market.promotion_rules
                WHERE tenant = t AND promotion_id = promotion AND rule_type = lane AND attribute = attr) THEN
            RETURN invalid;
        END IF;
        step := step + 1;
        rid := 'pr_' || tag || promotion || '_' || (base + step);
        INSERT INTO market.promotion_rules (tenant, id, promotion_id, rule_type, attribute, operator,
                description, rule_values, seq)
            VALUES (t, rid, promotion, lane, attr, item->>'operator',
                COALESCE(NULLIF(item->>'description', ''), 'Rule on ' || attr), item->'values', base + step);
        reply := jsonb_set(reply, '{created}', reply->'created' || market.promotion_rule_doc(t, rid));
    END LOOP;

    IF reply->'created' = '[]'::jsonb AND reply->'updated' = '[]'::jsonb AND reply->'deleted' = '[]'::jsonb THEN
        RETURN invalid;
    END IF;
    RETURN jsonb_build_object('created', reply->'created', 'updated', reply->'updated', 'deleted',
        jsonb_build_object('ids', reply->'deleted', 'object', 'promotion-rule', 'deleted', true));
EXCEPTION WHEN unique_violation OR foreign_key_violation THEN RETURN conflict;
END $$;
