DO $$
DECLARE
    mapped text[] := ARRAY['products','taxonomy','catalog_links','customers','addresses',
        'groups','group_members','variants','variant_inventory','variant_prices','locations','stock_levels','checkout_holds',
        'pricelists','quantity_prices','price_rules','carts','lines','orders','payment_collections',
        'payment_sessions','payment_captures','refunds'];
    history text[] := ARRAY['audit','audit_logs','outbox','event_deliveries','event_attempts','event_discards',
        'event_payloads','indexjobs_changes'];
    reference_data text[] := ARRAY['capabilities','country_catalog','currency_catalog',
        'event_subscribers','promotion_rule_attributes','view_computed_columns',
        'view_entity_overrides','view_field_overrides','view_relation_filters'];
    entry record;
    row_count bigint;
    conflicts text;
BEGIN
    FOR entry IN SELECT tablename FROM pg_tables WHERE schemaname = 'market' ORDER BY tablename LOOP
        EXECUTE format('SELECT count(*) FROM market.%I', entry.tablename) INTO row_count;
        INSERT INTO source_counts VALUES (entry.tablename, row_count, CASE
            WHEN entry.tablename = ANY(mapped) THEN 'mapped'
            WHEN entry.tablename = ANY(history) THEN 'retained in legacy snapshot'
            WHEN entry.tablename = ANY(reference_data) THEN 'legacy reference data'
            ELSE 'unsupported' END);
    END LOOP;

    IF EXISTS (
        SELECT FROM unnest(mapped || history || reference_data) AS expected(name)
        WHERE NOT EXISTS (SELECT FROM source_counts WHERE source_table = expected.name)
    ) THEN
        RAISE EXCEPTION 'Legacy snapshot is missing required tables from the current market migrations';
    END IF;

    SELECT string_agg(format('%s (%s rows)', source_table, rows), ', ' ORDER BY source_table)
    INTO conflicts FROM source_counts WHERE handling = 'unsupported' AND rows > 0;
    IF conflicts IS NOT NULL THEN
        RAISE EXCEPTION 'Unsupported populated legacy tables: %', conflicts;
    END IF;
END $$;

-- Exclude active commerce on the destination. The native installer adds some
-- reference customers, taxonomy, stores and groups, whose collisions also fail.
SELECT pg_temp.require(
    NOT EXISTS (SELECT FROM public.product)
    AND NOT EXISTS (SELECT FROM public.cart)
    AND NOT EXISTS (SELECT FROM public."order")
    AND NOT EXISTS (SELECT FROM public.payment_collection)
    AND NOT EXISTS (SELECT FROM public.inventory_level)
    AND NOT EXISTS (SELECT FROM public.notification)
    AND NOT EXISTS (SELECT FROM critical.commands)
    AND NOT EXISTS (SELECT FROM critical.tasks),
    'The native target has commerce or runtime data. Use a fresh target without native/seed.sql');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.products
    WHERE id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR tenant COLLATE "C" !~ '^[A-Za-z0-9._@~-]{1,96}$'
       OR title !~ '[^[:space:]]' OR octet_length(title) > 512
       OR unit_price > 100000000 OR stock > 1000000
       OR publication NOT IN ('published','draft','proposed','rejected') OR channel_scoped
       OR NOT manage_inventory OR shipping_profile_id IS NOT NULL OR draft_options IS NOT NULL
       OR jsonb_typeof(metadata) IS DISTINCT FROM 'object'
       OR metadata ?| ARRAY['tenant','subject','external_id','unit_of_measure','requires_shipping']
), 'Unsupported product identifier, stock or price, channel scope, inventory policy, shipping profile, options or metadata');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.customers s JOIN public.customer d
      ON (d.metadata->>'tenant' = s.tenant AND d.metadata->>'subject' = s.subject)
      OR (lower(d.email) = lower(s.email) AND d.has_account = s.has_account)
), 'Customer subject or email conflicts with a seeded native profile');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.taxonomy s
    JOIN shop.taxonomy_rows(s.tenant, s.kind, NULL) AS d ON d.id = s.id
), 'Taxonomy identifier conflicts with a seeded native entry');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.event_deliveries WHERE state NOT IN ('delivered','failed')
), 'Legacy event deliveries are still active');

-- These are definitions seeded by the legacy migrations. Refuse altered
-- definitions rather than assuming that the native versions replace them.
DO $$
DECLARE
    baseline record;
    actual text;
BEGIN
    FOR baseline IN SELECT * FROM (VALUES
        ('capabilities','4cbecc0109473d338615ce7ae9952b9e1b6412719224b506cd1bd74d7a090e0a'),
        ('country_catalog','e183803a30f1bfe8582f49e69cff7700cd0f1ee608080b965acf9bcc49b0c150'),
        ('currency_catalog','9278f046ea99f77c1ed0806a9ff80093f5aa5207bc342714eb1fc86175bcbb3e'),
        ('event_subscribers','247df3277b99c01b1b94524189d29b32e2b7be75bc2f7259e0b95a3da9b9fd01'),
        ('promotion_rule_attributes','2eaec28544a4278637b4ff2d01462040523d39f38d5e31280d32b4ee1bb14053'),
        ('view_computed_columns','21b4d246bea2c80e0b4a1dc0554a696b568c1d31ebccb267e44fbad7596a88e0'),
        ('view_entity_overrides','2ba8fd6066fca5a850caa94f6daf055f9ac0ed2e8634707a287d0b21e4c80555'),
        ('view_field_overrides','5782426de5bdb283cdb15c6e06e50e69fddc3214083650620e0cc846ac30f154'),
        ('view_relation_filters','b285eeb3f8237ad618e31ed7f470bd35d01bc457e7f9f4e49cefa9c0c665dd10')
    ) tables(name,digest) LOOP
        EXECUTE format($query$
            SELECT encode(sha256(convert_to(coalesce(
                string_agg(r::text,E'\n' ORDER BY r::text COLLATE "C"),''),'UTF8')),'hex')
            FROM market.%I r
        $query$, baseline.name) INTO actual;
        IF actual <> baseline.digest THEN
            RAISE EXCEPTION 'Altered legacy reference data in market.%', baseline.name;
        END IF;
    END LOOP;
END $$;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.customers WHERE jsonb_typeof(metadata)<>'object'
) AND NOT EXISTS (
    SELECT FROM market.addresses a WHERE jsonb_typeof(a.metadata)<>'object'
        OR NOT EXISTS (SELECT FROM market.customers c WHERE c.tenant=a.tenant AND c.subject=a.subject)
) AND NOT EXISTS (
    SELECT FROM market.groups WHERE jsonb_typeof(metadata)<>'object'
) AND NOT EXISTS (
    SELECT FROM market.group_members l
    WHERE NOT EXISTS (SELECT FROM market.customers c WHERE c.tenant=l.tenant AND c.subject=l.subject)
), 'Unsupported customer metadata or an address or membership without its customer');
