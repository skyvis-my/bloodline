SET search_path = market, pg_catalog;

-- The view configurations endpoint advertises the columns an entity can be shown by.
-- Medusa does not store that list: it generates one from the model. Every scalar property
-- becomes a column, a to-one relationship contributes one column per scalar on the related
-- entity instead of an object column, injected display columns carry the fields they render
-- from, and two registries decide the rest: the per-entity overrides (what is visible by
-- default, in what order, with which renderer) and the tenant's own property labels.
-- The commerce schema holds the same inputs in Postgres: the market tables, their
-- (tenant, column) -> (tenant, id) foreign keys, and the registries below. Keeping the
-- generator here means a new table or a relabelled column shows up without a rebuild, and
-- the endpoint stays a read. Reverse (to-many) relationships are the one upstream input
-- this schema cannot answer on its own: an Admin list route filters by whatever keys it
-- chooses, not by `<relation>.id`, so those columns need a declared filter key per list and
-- are not generated here.

CREATE TABLE market.view_entity_overrides (
    entity          text        NOT NULL PRIMARY KEY,
    exclude_fields  text[]      NOT NULL DEFAULT '{}'::text[],
    CHECK (entity COLLATE "C" ~ '^[a-z][a-z0-9_]{0,63}$'),
    CHECK (coalesce(array_length(exclude_fields, 1), 0) <= 64),
    CHECK (array_to_string(exclude_fields, ' ') COLLATE "C" ~ '^[a-zA-Z0-9_. ]*$')
);

-- One row per column an entity treats specially. A missing row means the generated default:
-- hidden, ordered by kind, filtered and sorted as its type allows.
CREATE TABLE market.view_field_overrides (
    entity      text        NOT NULL,
    field       text        NOT NULL,
    visible     boolean     NOT NULL DEFAULT false,
    sort_order  integer,
    render_mode text,
    metadata    jsonb,
    filterable  boolean     NOT NULL DEFAULT true,
    sortable    boolean     NOT NULL DEFAULT true,
    PRIMARY KEY (entity, field),
    CHECK (entity COLLATE "C" ~ '^[a-z][a-z0-9_]{0,63}$'),
    CHECK (field COLLATE "C" ~ '^[a-z][a-zA-Z0-9_.]{0,127}$'),
    CHECK (sort_order IS NULL OR sort_order BETWEEN 0 AND 1000000),
    CHECK (render_mode IS NULL OR (btrim(render_mode) <> '' AND octet_length(render_mode) <= 64)),
    CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object')
);

-- How a relationship filter posts its choice. `field` names the relationship, so the row
-- keeps working when the column arrives; anything left NULL is read from the schema instead.
CREATE TABLE market.view_relation_filters (
    entity         text        NOT NULL,
    field          text        NOT NULL,
    display_field  text,
    multiple       boolean     NOT NULL DEFAULT false,
    endpoint       text,
    filter_key     text,
    PRIMARY KEY (entity, field),
    CHECK (entity COLLATE "C" ~ '^[a-z][a-z0-9_]{0,63}$'),
    CHECK (field COLLATE "C" ~ '^[a-z][a-zA-Z0-9_]{0,63}$'),
    CHECK (display_field IS NULL OR display_field COLLATE "C" ~ '^[a-z][a-zA-Z0-9_.]{0,63}$'),
    CHECK (endpoint IS NULL OR endpoint COLLATE "C" ~ '^/[a-z0-9][a-z0-9/_-]{0,126}$'),
    CHECK (filter_key IS NULL OR filter_key COLLATE "C" ~ '^[a-zA-Z0-9_.-]{1,64}$')
);

-- Columns no table stores but the tables show: a name built from a relation, a count over a
-- list, a status derived from two records. `render_mode` names the renderer and
-- `required_fields` the paths it reads, so the client fetches them with the row. A column
-- without a renderer filters only.
CREATE TABLE market.view_computed_columns (
    entity           text        NOT NULL,
    id               text        NOT NULL,
    ordinal          integer     NOT NULL,
    name             text        NOT NULL,
    description      text,
    render_mode      text,
    category         text,
    context          text        NOT NULL DEFAULT 'display',
    data_type        text,
    visible          boolean     NOT NULL DEFAULT false,
    sortable         boolean     NOT NULL DEFAULT false,
    required_fields  text[]      NOT NULL DEFAULT '{}'::text[],
    optional_fields  text[]      NOT NULL DEFAULT '{}'::text[],
    metadata         jsonb,
    filter           jsonb,
    PRIMARY KEY (entity, id),
    UNIQUE (entity, ordinal),
    CHECK (entity COLLATE "C" ~ '^[a-z][a-z0-9_]{0,63}$'),
    CHECK (id COLLATE "C" ~ '^[a-z][a-zA-Z0-9_]{0,63}$'),
    CHECK (ordinal BETWEEN 1 AND 1000),
    CHECK (name = btrim(name) AND octet_length(name) BETWEEN 1 AND 128),
    CHECK (description IS NULL OR (description = btrim(description) AND octet_length(description) <= 512)),
    CHECK (render_mode IS NULL OR (render_mode = btrim(render_mode) AND octet_length(render_mode) <= 64)),
    CHECK (category IS NULL OR category COLLATE "C" ~ '^[a-z][a-z_-]{0,63}$'),
    CHECK (context IN ('display', 'filter', 'both')),
    CHECK (data_type IS NULL OR data_type IN ('string','number','boolean','date','currency','enum','object')),
    CHECK (coalesce(array_length(required_fields, 1), 0) <= 32),
    CHECK (coalesce(array_length(optional_fields, 1), 0) <= 32),
    CHECK (array_to_string(required_fields, ' ') COLLATE "C" ~ '^[a-zA-Z0-9_.* ]*$'),
    CHECK (array_to_string(optional_fields, ' ') COLLATE "C" ~ '^[a-zA-Z0-9_.* ]*$'),
    CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object'),
    CHECK (filter IS NULL OR (jsonb_typeof(filter) = 'object' AND filter ? 'enabled'))
);

-- Orders carries its address, line and quote payloads as documents. Upstream models each as
-- a relationship and reads them through the display columns below, so they are not columns.
INSERT INTO market.view_entity_overrides (entity, exclude_fields) VALUES
    ('orders', ARRAY['items','quote','details','shipping_address','billing_address']);

INSERT INTO market.view_field_overrides
    (entity, field, visible, sort_order, render_mode, metadata, filterable, sortable) VALUES
    ('orders','display_id',true,100,NULL,NULL,true,true),
    ('orders','custom_display_id',false,101,NULL,NULL,true,true),
    ('orders','created_at',true,200,NULL,NULL,true,true),
    ('orders','customer_display',true,300,NULL,NULL,true,true),
    ('orders','sales_channel.name',true,400,NULL,NULL,true,true),
    ('orders','payment_status',true,500,NULL,'{"resolver":"order_payment_status"}'::jsonb,false,true),
    ('orders','fulfillment_status',true,600,NULL,'{"resolver":"order_fulfillment_status"}'::jsonb,false,true),
    ('orders','total',true,700,NULL,NULL,true,true),
    ('orders','order_shipping_country_display',true,800,NULL,NULL,true,true),
    ('products','product_display',true,100,NULL,NULL,true,true),
    ('products','collection.title',true,200,NULL,NULL,true,true),
    ('products','sales_channels_display',true,300,NULL,NULL,true,true),
    ('products','variants_count',true,400,NULL,NULL,true,true),
    ('products','status',true,500,NULL,'{"resolver":"product_status"}'::jsonb,true,true),
    ('customers','email',true,100,NULL,NULL,true,true),
    ('customers','customer_name',true,200,NULL,NULL,true,true),
    ('customers','has_account',true,300,NULL,NULL,true,true),
    ('customers','created_at',true,400,NULL,NULL,true,true),
    ('groups','name',true,100,NULL,NULL,true,true),
    ('groups','customers_count',true,200,NULL,NULL,true,true),
    ('groups','created_at',true,300,NULL,NULL,true,true),
    ('groups','updated_at',true,400,NULL,NULL,true,true),
    ('pricelists','title',true,100,NULL,NULL,true,true),
    ('pricelists','status',true,200,NULL,'{"resolver":"price_list_status"}'::jsonb,true,true),
    ('pricelists','price_overrides',true,300,NULL,NULL,true,true),
    ('channels','name',true,100,NULL,NULL,true,true),
    ('channels','description',true,200,NULL,NULL,true,true),
    ('channels','is_disabled',true,300,'status','{"resolver":"sales_channel_status"}'::jsonb,true,true),
    ('channels','created_at',true,400,NULL,NULL,true,true),
    ('channels','updated_at',true,500,NULL,NULL,true,true),
    ('regions','name',true,100,NULL,NULL,true,true),
    ('regions','region_country_display',true,200,NULL,NULL,true,true),
    ('regions','payment_providers_display',true,300,NULL,NULL,true,true),
    ('campaigns','name',true,100,NULL,NULL,true,true),
    ('campaigns','description',true,200,NULL,NULL,true,true),
    ('campaigns','campaign_identifier',true,300,NULL,NULL,true,true),
    ('campaigns','starts_at',true,400,NULL,NULL,true,true),
    ('campaigns','ends_at',true,500,NULL,NULL,true,true),
    ('locations','name',true,100,NULL,NULL,true,true),
    ('locations','location_address_display',true,200,NULL,NULL,true,true),
    ('locations','shipping_fulfillment',true,300,NULL,NULL,true,true),
    ('locations','pickup_fulfillment',true,400,NULL,NULL,true,true),
    ('locations','location_sales_channels',true,500,NULL,NULL,true,true),
    ('users','email',true,100,NULL,NULL,true,true),
    ('users','first_name',true,200,NULL,NULL,true,true),
    ('users','last_name',true,300,NULL,NULL,true,true),
    ('users','created_at',true,400,NULL,NULL,true,true),
    ('users','updated_at',true,500,NULL,NULL,true,true),
    ('api_keys','title',true,100,NULL,NULL,true,true),
    ('api_keys','redacted',true,200,'api_key_token',NULL,true,true),
    ('api_keys','type',true,300,'api_key_type',NULL,true,true),
    ('api_keys','revoked_at',true,400,'status','{"resolver":"api_key_status"}'::jsonb,true,true),
    ('api_keys','last_used_at',true,500,NULL,NULL,true,true),
    ('api_keys','created_at',true,600,NULL,NULL,true,true);

-- Promotions are stored on the price rule rows and requested under their own entity name, so
-- the promotion columns are registered for both until a promotions view separates them.
INSERT INTO market.view_field_overrides (entity, field, visible, sort_order)
SELECT named.kind, listed.field, listed.visible, listed.sort_order
FROM (VALUES ('code',true,100), ('method',true,200), ('status_display',true,300))
        AS listed(field, visible, sort_order),
     unnest(ARRAY['price_rules','promotions']) AS named(kind);

INSERT INTO market.view_relation_filters
    (entity, field, display_field, multiple, endpoint, filter_key) VALUES
    ('orders','region','name',true,NULL,'region_id'),
    ('orders','customer','email',true,NULL,'customer_id'),
    ('orders','sales_channel','name',true,NULL,'sales_channel_id'),
    ('products','sales_channels','name',true,NULL,'sales_channel_id'),
    ('products','collection','title',true,'/admin/collections','collection_id'),
    ('products','type','value',true,NULL,'type_id'),
    ('products','tags','value',true,NULL,'tag_id'),
    ('products','categories','name',true,NULL,'category_id'),
    ('customers','groups','name',true,NULL,NULL),
    ('groups','customers','email',true,NULL,'customers'),
    ('locations','sales_channels','name',true,NULL,'sales_channel_id'),
    ('locations','address',NULL,false,NULL,'address_id'),
    ('reservations','inventory_item','sku',true,NULL,'inventory_item_id'),
    ('price_rules','campaign','name',true,NULL,'campaign_id'),
    ('promotions','campaign','name',true,NULL,'campaign_id');

INSERT INTO market.view_computed_columns
    (entity, id, ordinal, name, description, render_mode, category, visible,
     required_fields, optional_fields, metadata) VALUES
    ('orders','customer_display',1,'Customer','Customer name and contact information','name','relationship',true,
        ARRAY['customer.first_name','customer.last_name','customer.email'],ARRAY['customer.phone'],
        '{"name_source":"customer","fallback_fields":["customer.email","customer.phone"],
          "empty_label_key":"customers.guest","empty_label":"Guest"}'::jsonb),
    ('orders','shipping_address_display',2,'Shipping Address','Shipping address summary','address','relationship',false,
        ARRAY['shipping_address.city','shipping_address.country_code'],
        ARRAY['shipping_address.address_1','shipping_address.province','shipping_address.postal_code'],
        '{"address_field":"shipping_address"}'::jsonb),
    ('orders','billing_address_display',3,'Billing Address','Billing address summary','address','relationship',false,
        ARRAY['billing_address.city','billing_address.country_code'],
        ARRAY['billing_address.address_1','billing_address.province','billing_address.postal_code'],
        '{"address_field":"billing_address"}'::jsonb),
    ('orders','order_shipping_country_display',4,'Country','Shipping country','country_code','metadata',true,
        ARRAY['shipping_address.country_code'],ARRAY[]::text[],
        '{"country_code_field":"shipping_address.country_code"}'::jsonb),
    ('products','product_display',1,'Product','Product title and thumbnail','product_info','computed',true,
        ARRAY['title','thumbnail'],ARRAY['handle'],NULL),
    ('products','variants_count',2,'Variants','Number of product variants','count','metric',true,
        ARRAY['variants.id'],ARRAY[]::text[],'{"list_field":"variants"}'::jsonb),
    ('products','categories_display',3,'Categories','Product categories','badges','relationship',false,
        ARRAY['categories.name'],ARRAY[]::text[],'{"display_field":"name","list_field":"categories"}'::jsonb),
    ('products','sales_channels_display',4,'Sales Channels','Sales channels the product is available in','badges','relationship',true,
        ARRAY['sales_channels.name'],ARRAY[]::text[],'{"list_field":"sales_channels","display_field":"name"}'::jsonb),
    ('customers','customer_name',1,'Name','Customer full name','name','computed',true,
        ARRAY['first_name','last_name'],ARRAY[]::text[],NULL),
    ('groups','customers_count',1,'Customers','Number of customers in the group','count','metric',true,
        ARRAY['customers.id'],ARRAY[]::text[],'{"list_field":"customers"}'::jsonb),
    ('pricelists','price_overrides',1,'Price overrides','Number of price overrides in the price list',
        'price_overrides_count','metric',true,ARRAY[]::text[],ARRAY[]::text[],NULL),
    ('regions','region_country_display',1,'Countries','Countries in the region','region_countries','relationship',true,
        ARRAY['countries.iso_2'],ARRAY[]::text[],NULL),
    ('regions','payment_providers_display',2,'Payment providers','Payment providers enabled for the region',
        'region_payment_providers','relationship',true,ARRAY['payment_providers.id'],ARRAY[]::text[],NULL),
    ('locations','location_address_display',1,'Address','Formatted stock location address','address','relationship',true,
        ARRAY['address.*'],ARRAY[]::text[],'{"address_field":"address"}'::jsonb),
    ('locations','location_country_display',2,'Country','Stock location country','country_code','metadata',true,
        ARRAY['address.country_code'],ARRAY[]::text[],'{"country_code_field":"address.country_code"}'::jsonb),
    ('locations','shipping_fulfillment',3,'Shipping','Whether shipping fulfillment is enabled',
        'stock_location_shipping','metadata',true,ARRAY['fulfillment_sets.type'],ARRAY[]::text[],NULL),
    ('locations','pickup_fulfillment',4,'Pickup','Whether pickup fulfillment is enabled',
        'stock_location_pickup','metadata',true,ARRAY['fulfillment_sets.type'],ARRAY[]::text[],NULL),
    ('locations','location_sales_channels',5,'Connected sales channels','Sales channels served by the location',
        'stock_location_sales_channels','relationship',true,ARRAY['sales_channels.name'],ARRAY[]::text[],NULL),
    ('reservations','reservation_location_filter',1,'Location','Stock location',NULL,'relationship',false,
        ARRAY[]::text[],ARRAY[]::text[],NULL);

UPDATE market.view_computed_columns SET context = 'filter',
    filter = '{"enabled":true,"operators":["in"],"relationship":{"entity":"locations","value_field":"id",
                "display_field":"name","multiple":true,"endpoint":"/admin/locations",
                "filter_key":"location_id"}}'::jsonb
WHERE entity = 'reservations' AND id = 'reservation_location_filter';

INSERT INTO market.view_computed_columns
    (entity, id, ordinal, name, description, render_mode, category, visible, required_fields, metadata)
SELECT named.kind, listed.id, listed.ordinal, listed.name, listed.description, listed.render_mode,
       listed.category, listed.visible, listed.required_fields, listed.metadata
FROM (VALUES
    ('method',1,'Method','Whether the promotion is automatic or code based','promotion_method','computed',true,
        ARRAY['is_automatic'],NULL::jsonb),
    ('status_display',2,'Status','Promotion status (derived from status and campaign)','status','computed',true,
        ARRAY['status','campaign.starts_at','campaign.ends_at','campaign.budget.type','campaign.budget.limit',
              'campaign.budget.used'],'{"resolver":"promotion_status"}'::jsonb)
        ) AS listed(id, ordinal, name, description, render_mode, category, visible, required_fields, metadata),
     unnest(ARRAY['price_rules','promotions']) AS named(kind);

-- A column name reads as words: `unit_price` becomes Unit Price and `createdAt` Create At.
CREATE FUNCTION market.view_label(raw text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    words text[];
    word text;
    shown text := '';
BEGIN
    IF raw IS NULL OR raw = '' THEN RETURN raw; END IF;
    words := string_to_array(
        btrim(regexp_replace(regexp_replace(raw, '_', ' ', 'g'), '([A-Z])', ' \1', 'g')), ' ');
    FOREACH word IN ARRAY words LOOP
        IF word = '' THEN CONTINUE; END IF;
        shown := shown || CASE WHEN shown = '' THEN '' ELSE ' ' END
            || upper(left(word, 1)) || lower(substr(word, 2));
    END LOOP;
    RETURN shown;
END $$;

-- The scalar type a column stores by, read from its name first the way the model is declared:
-- a `*_at` is a moment, a `*_total` is money, `is_*` answers a question. A column the schema
-- pins to a fixed set of values is an enum, whatever it is called.
CREATE FUNCTION market.view_type(col text, pg text, choices jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    data_type text;
    render text;
    semantic text;
BEGIN
    IF col ~ '_at$' OR col ~ '_date$' THEN
        IF col ~ '_date$' THEN render := 'date'; semantic := 'date';
        ELSE render := 'datetime'; semantic := 'timestamp';
        END IF;
    ELSIF col ~ '(total|amount|price)$' OR col IN ('subtotal','tax_total','shipping_total','discount_total') THEN
        render := 'currency'; semantic := 'currency';
    ELSIF col ~ 'status$' OR col = 'state' THEN
        render := 'status'; semantic := 'status';
    ELSIF col ~ '(^|_)email$' THEN
        render := 'email'; semantic := 'contact';
    ELSIF col ~ '(^|_)phone$' THEN
        render := 'phone'; semantic := 'contact';
    ELSIF col ~ 'country_code$' THEN
        render := 'country_code'; semantic := 'location';
    ELSIF col = 'currency_code' THEN
        render := 'text'; semantic := 'currency_code';
    ELSIF col ~ '(^|_)url$' THEN
        render := 'url'; semantic := 'url';
    ELSIF col IN ('thumbnail','avatar') OR col ~ '_image$' THEN
        render := 'image'; semantic := 'image';
    ELSIF col = 'id' THEN
        render := 'id'; semantic := 'identifier';
    ELSIF col IN ('display_id','custom_display_id') THEN
        render := 'display_id'; semantic := 'identifier';
    ELSIF col ~ '_id$' THEN
        render := 'id'; semantic := 'identifier';
    ELSIF col IN ('handle','code') THEN
        render := 'text'; semantic := 'identifier';
    ELSIF col = 'count' OR col ~ '_count$' OR col ~ 'quantity$' THEN
        render := 'number'; semantic := 'count';
    ELSIF col ~ '^(is_|has_|can_)' THEN
        render := 'boolean'; semantic := 'boolean';
    ELSIF col = 'metadata' THEN
        render := 'json'; semantic := 'metadata';
    ELSIF choices IS NOT NULL THEN
        render := 'status'; semantic := 'enum';
    ELSIF pg IN ('text','character varying','character','bytea','USER-DEFINED') THEN
        render := 'text'; semantic := 'string';
    ELSIF pg IN ('smallint','integer','bigint') THEN
        render := 'number'; semantic := 'int';
    ELSIF pg IN ('numeric','real','double precision') THEN
        render := 'number'; semantic := 'decimal';
    ELSIF pg = 'boolean' THEN
        render := 'boolean'; semantic := 'boolean';
    ELSIF pg IN ('timestamp with time zone','timestamp without time zone') THEN
        render := 'datetime'; semantic := 'datetime';
    ELSIF pg IN ('json','jsonb') THEN
        render := 'json'; semantic := 'json';
    ELSE
        render := 'text'; semantic := 'string';
    END IF;

    IF col ~ '_at$' THEN
        data_type := 'date';
    ELSIF col ~ '(total|amount|price)$' THEN
        data_type := 'currency';
    ELSIF choices IS NOT NULL THEN
        data_type := 'enum';
    ELSIF col ~ '^(is_|has_|can_)' THEN
        data_type := 'boolean';
    ELSIF col = 'metadata' THEN
        data_type := 'object';
    ELSIF pg IN ('smallint','integer','bigint','numeric','real','double precision') THEN
        data_type := 'number';
    ELSIF pg IN ('date','timestamp with time zone','timestamp without time zone') THEN
        data_type := 'date';
    ELSIF pg = 'boolean' THEN
        data_type := 'boolean';
    ELSIF pg IN ('json','jsonb') THEN
        data_type := 'object';
    ELSE
        data_type := 'string';
    END IF;

    RETURN jsonb_build_object('data_type', data_type, 'semantic_type', semantic, 'render_mode', render);
END $$;

CREATE FUNCTION market.view_operators(data_type text) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE data_type
        WHEN 'string' THEN '["eq","ne","contains","startsWith","endsWith","in","nin"]'::jsonb
        WHEN 'number' THEN '["eq","ne","gt","gte","lt","lte","in","nin"]'::jsonb
        WHEN 'boolean' THEN '["eq"]'::jsonb
        WHEN 'date' THEN '["eq","ne","gt","gte","lt","lte"]'::jsonb
        WHEN 'currency' THEN '["eq","ne","gt","gte","lt","lte"]'::jsonb
        WHEN 'enum' THEN '["eq","ne","in","nin"]'::jsonb
        ELSE '[]'::jsonb
    END
$$;

-- A column the schema allows exactly two or more of a fixed set of values to hold is a
-- choice list, and the constraint is the only place the options are written down.
CREATE FUNCTION market.view_enum(named text, col text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH pinned AS (
        SELECT pg_get_constraintdef(c.oid) AS def
        FROM pg_constraint c
        JOIN pg_class t ON t.oid = c.conrelid AND t.relname = named
        JOIN pg_namespace n ON n.oid = t.relnamespace AND n.nspname = 'market'
        WHERE c.contype = 'c'
          AND (regexp_match(pg_get_constraintdef(c.oid), '^CHECK \(\((\w+) = ANY \(ARRAY'))[1] = col
        ORDER BY c.conname
        LIMIT 1
    ), picked AS (
        SELECT r.m[1] AS value, r.at
        FROM pinned
        CROSS JOIN LATERAL regexp_matches(pinned.def, '''([^'']+)''::', 'g')
            WITH ORDINALITY AS r(m, at)
    )
    SELECT CASE WHEN count(*) < 2 THEN NULL ELSE jsonb_agg(value ORDER BY at) END FROM picked
$$;

-- The columns of every market table, minus the isolation column no view shows. Array
-- columns are read as their element type, the way a list of strings is a text field.
CREATE FUNCTION market.view_cells() RETURNS TABLE(source text, col text, at integer, pg text)
LANGUAGE sql STABLE AS $$
    SELECT c.table_name, c.column_name, c.ordinal_position,
           CASE WHEN c.data_type = 'ARRAY' THEN
                    CASE btrim(c.udt_name, '_')
                        WHEN 'varchar' THEN 'character varying'
                        WHEN 'bpchar' THEN 'character'
                        WHEN 'bool' THEN 'boolean'
                        WHEN 'int2' THEN 'smallint'
                        WHEN 'int4' THEN 'integer'
                        WHEN 'int8' THEN 'bigint'
                        WHEN 'float4' THEN 'real'
                        WHEN 'float8' THEN 'double precision'
                        WHEN 'timestamp' THEN 'timestamp without time zone'
                        WHEN 'timestamptz' THEN 'timestamp with time zone'
                        WHEN 'time' THEN 'time without time zone'
                        ELSE btrim(c.udt_name, '_')
                    END
                ELSE c.data_type END
    FROM information_schema.columns c
    WHERE c.table_schema = 'market' AND c.column_name <> 'tenant'
$$;

-- The to-one relationships of an entity: a column that points at one row of another entity,
-- named after what it points at once the `_id` is dropped.
CREATE FUNCTION market.view_links(named text)
RETURNS TABLE(column_name text, field text, target text)
LANGUAGE sql STABLE AS $$
    WITH keyed AS (
        SELECT DISTINCT src.relname AS tbl, cls.relname AS target,
               (SELECT a.attname FROM unnest(f.conkey) WITH ORDINALITY AS k(n, at)
                  JOIN pg_attribute a ON a.attrelid = f.conrelid AND a.attnum = k.n
                 WHERE a.attname <> 'tenant') AS column_name,
               (SELECT count(*) FROM unnest(f.conkey) k
                  JOIN pg_attribute a ON a.attrelid = f.conrelid AND a.attnum = k
                 WHERE a.attname = 'tenant') AS owns_tenant,
               (SELECT count(*) FROM unnest(f.confkey) k
                  JOIN pg_attribute a ON a.attrelid = f.confrelid AND a.attnum = k
                 WHERE a.attname IN ('tenant','id')) AS points_entity
        FROM pg_constraint f
        JOIN pg_class src ON src.oid = f.conrelid AND src.relname = named
        JOIN pg_class cls ON cls.oid = f.confrelid
        JOIN pg_namespace n ON n.oid = cls.relnamespace AND n.nspname = 'market'
        WHERE f.contype = 'f' AND array_length(f.conkey, 1) = 2
    )
    SELECT column_name,
           CASE WHEN column_name ~ '_id$' THEN left(column_name, length(column_name) - 3)
                ELSE column_name END,
           target
    FROM keyed
    WHERE owns_tenant = 1 AND points_entity = 2
      AND column_name IS NOT NULL AND column_name NOT IN ('tenant','id')
$$;

-- What a picker for a related entity labels its choices with: a name if it has one, then the
-- other fields a person recognises, then any text field at all.
CREATE FUNCTION market.view_display(target text) RETURNS text
LANGUAGE sql STABLE AS $$
    WITH words AS (
        SELECT col, at FROM market.view_cells() WHERE source = target
          AND pg IN ('text','character varying','character')
    )
    SELECT COALESCE(
        (SELECT col FROM words
          WHERE col = ANY(ARRAY['name','title','value','label','email','display_id','display_name'])
          ORDER BY array_position(ARRAY['name','title','value','label','email','display_id','display_name'], col)
          LIMIT 1),
        (SELECT col FROM words ORDER BY at LIMIT 1),
        'name')
$$;

CREATE FUNCTION market.view_link_filter(named text, field text, target text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'entity', target,
        'value_field', 'id',
        'display_field', COALESCE(r.display_field, market.view_display(target)),
        'multiple', COALESCE(r.multiple, false),
        'endpoint', COALESCE(r.endpoint, '/admin/' || replace(target, '_', '-')),
        'filter_key', r.filter_key)
    FROM (SELECT named AS holder, field AS relation) declared
    LEFT JOIN market.view_relation_filters r
           ON r.entity = declared.holder AND r.field = declared.relation
$$;

-- The advertised columns of one entity, in the order a table shows them.
CREATE FUNCTION market.view_columns_for(t text, raw text) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH picked AS (SELECT market.view_entity(raw) AS named),
    hidden AS (SELECT COALESCE(o.exclude_fields, '{}'::text[]) AS fields
               FROM picked p LEFT JOIN market.view_entity_overrides o ON o.entity = p.named),
    own AS (SELECT c.col, c.at, c.pg, l.field, l.target
            FROM picked p
            JOIN market.view_cells() c ON c.source = p.named
            LEFT JOIN LATERAL market.view_links(p.named) l ON l.column_name = c.col),
    shown AS (
        SELECT o.at::bigint * 10000 AS placed, o.col AS path, o.col AS word, o.pg,
               market.view_enum(p.named, o.col) AS choices,
               NULL::text AS link, NULL::text AS other
        FROM picked p
        JOIN own o ON true
        JOIN hidden h ON true
        WHERE o.field IS NULL
          AND NOT (o.col = ANY(h.fields))
          AND o.col !~ '(_link$|^raw_)'
        UNION ALL
        SELECT (o.at::bigint * 10000) + r.at, o.field || '.' || r.col, r.col, r.pg,
               market.view_enum(o.target, r.col), o.field, o.target
        FROM picked p
        JOIN own o ON o.field IS NOT NULL
        JOIN hidden h ON true
        JOIN market.view_cells() r ON r.source = o.target
        WHERE NOT (o.field = ANY(h.fields))
    ), shaped AS (
        SELECT s.placed, s.path, s.word, s.link, s.other, s.choices,
               s.link IS NOT NULL AS nested,
               v.kind ->> 'data_type' AS data_type,
               v.kind ->> 'semantic_type' AS semantic_type,
               v.kind ->> 'render_mode' AS render_mode
        FROM shown s
        CROSS JOIN LATERAL (SELECT market.view_type(s.word, s.pg, s.choices) AS kind) v
    ), offered AS (
        SELECT sh.placed,
            jsonb_strip_nulls(jsonb_build_object(
                'id', sh.path,
                'name', COALESCE(lb.label, CASE WHEN sh.nested
                          THEN market.view_label(sh.link) || ' ' || market.view_label(sh.word)
                          ELSE market.view_label(sh.word) END),
                'field', sh.path,
                'data_type', sh.data_type,
                'semantic_type', sh.semantic_type,
                'render_mode', COALESCE(fo.render_mode, sh.render_mode),
                'context', 'both',
                'default_visible', COALESCE(fo.visible, false),
                'sortable', CASE WHEN sh.nested THEN false
                          ELSE sh.data_type <> 'object' AND COALESCE(fo.sortable, true) END,
                'hideable', true,
                'default_order', COALESCE(fo.sort_order, CASE WHEN sh.nested THEN 950 ELSE 900 END),
                'category', CASE WHEN sh.nested THEN 'relationship'
                          WHEN sh.semantic_type = 'identifier' THEN 'identifier'
                          WHEN sh.semantic_type = 'timestamp' THEN 'timestamp'
                          WHEN sh.semantic_type = 'status' THEN 'status'
                          WHEN sh.semantic_type IN ('currency','count') THEN 'metric'
                          ELSE 'field' END,
                'metadata', fo.metadata,
                'description', lb.description,
                'filter', CASE
                    WHEN COALESCE(fo.filterable, true) = false THEN '{"enabled":false}'::jsonb
                    WHEN sh.data_type = 'object'
                      OR sh.semantic_type IN ('object','json','metadata')
                      OR sh.word ~ '(_link$|^raw_)' THEN '{"enabled":false}'::jsonb
                    ELSE jsonb_build_object('enabled', true,
                              'operators', market.view_operators(sh.data_type))
                         || CASE WHEN sh.data_type = 'enum' AND sh.choices IS NOT NULL
                                 THEN jsonb_build_object('enumValues', sh.choices)
                                 ELSE '{}'::jsonb END
                         || CASE WHEN sh.nested AND sh.word = 'id'
                                 THEN jsonb_build_object('relationship',
                                          market.view_link_filter(pk.named, sh.link, sh.other))
                                 ELSE '{}'::jsonb END
                END,
                'source', jsonb_build_object('module', 'market', 'entity', pk.named),
                'custom_label', lb.id IS NOT NULL,
                'label_id', lb.id)) AS body
        FROM shaped sh
        JOIN picked pk ON true
        LEFT JOIN market.view_field_overrides fo ON fo.entity = pk.named AND fo.field = sh.path
        LEFT JOIN market.property_labels lb
               ON lb.tenant = t AND lb.entity = pk.named AND lb.property = sh.path
    ), added AS (
        SELECT (10000000 + cc.ordinal)::bigint AS placed,
            jsonb_strip_nulls(jsonb_build_object(
                'id', cc.id,
                'name', COALESCE(lb.label, cc.name),
                'description', COALESCE(lb.description, cc.description),
                'field', cc.id,
                'sortable', cc.sortable,
                'hideable', true,
                'default_visible', cc.visible OR COALESCE(fo.visible, false),
                'data_type', COALESCE(cc.data_type, 'string'),
                'semantic_type', CASE WHEN cc.render_mode IS NULL THEN 'relationship' ELSE 'computed' END,
                'context', cc.context,
                'computed', CASE WHEN cc.render_mode IS NULL THEN NULL
                    ELSE jsonb_build_object('type', cc.render_mode,
                        'required_fields', to_jsonb(cc.required_fields),
                        'optional_fields', to_jsonb(cc.optional_fields)) END,
                'metadata', COALESCE(fo.metadata, cc.metadata),
                'render_mode', cc.render_mode,
                'default_order', COALESCE(fo.sort_order, 850),
                'category', COALESCE(cc.category, 'computed'),
                'filter', COALESCE(cc.filter, '{"enabled":false}'::jsonb),
                'source', jsonb_build_object('module', 'market', 'entity', pk.named),
                'custom_label', lb.id IS NOT NULL,
                'label_id', lb.id)) AS body
        FROM picked pk
        JOIN market.view_computed_columns cc ON cc.entity = pk.named
        LEFT JOIN market.view_field_overrides fo ON fo.entity = pk.named AND fo.field = cc.id
        LEFT JOIN market.property_labels lb
               ON lb.tenant = t AND lb.entity = pk.named AND lb.property = cc.id
        WHERE NOT EXISTS (SELECT 1 FROM offered o WHERE o.body ->> 'id' = cc.id)
    )
    SELECT CASE WHEN (SELECT named FROM picked) IS NULL THEN NULL::jsonb
                ELSE COALESCE((SELECT jsonb_agg(body ORDER BY (body ->> 'default_order')::int, placed)
                               FROM (SELECT placed, body FROM offered
                                     UNION ALL SELECT placed, body FROM added) listed), '[]'::jsonb)
    END
$$;
