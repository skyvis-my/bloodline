CREATE TABLE market.capabilities (
    kind     text  NOT NULL,
    key      text  NOT NULL,
    label    text  NOT NULL,
    requires text[] NOT NULL DEFAULT '{}',
    evidence text[] NOT NULL DEFAULT '{}',
    PRIMARY KEY (kind, key),
    CHECK (kind IN ('module','plugin','flag','provider')),
    CHECK (key COLLATE "C" ~ '^[a-z][a-z0-9_-]{0,63}$'),
    CHECK (octet_length(label) BETWEEN 1 AND 256)
);

CREATE TABLE market.tenant_capabilities (
    tenant        text    NOT NULL,
    kind          text    NOT NULL,
    key           text    NOT NULL,
    label         text    NOT NULL,
    enabled       boolean NOT NULL,
    registered_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    changed_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, kind, key),
    FOREIGN KEY (kind, key) REFERENCES market.capabilities (kind, key),
    CHECK (tenant COLLATE "C" ~ '^[a-zA-Z0-9_-]{1,64}$'),
    CHECK (kind IN ('module','plugin','flag','provider'))
);

CREATE FUNCTION market.capability_backed(wanted text[]) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT NOT EXISTS (
        SELECT 1 FROM unnest(coalesce(wanted,'{}'::text[])) AS r(item)
        WHERE CASE
            WHEN position('/' IN r.item) > 0 THEN NOT EXISTS (
                SELECT 1 FROM pg_catalog.pg_attribute a
                JOIN pg_catalog.pg_class rel ON rel.oid = a.attrelid
                JOIN pg_catalog.pg_namespace n ON n.oid = rel.relnamespace
                WHERE n.nspname = split_part(split_part(r.item, '/', 1), '.', 1)
                  AND rel.relname = split_part(split_part(r.item, '/', 1), '.', 2)
                  AND a.attname = split_part(r.item, '/', 2)
                  AND rel.relkind IN ('r','p')
                  AND a.attnum > 0 AND NOT a.attisdropped)
            ELSE NOT EXISTS (
                SELECT 1 FROM pg_catalog.pg_class rel
                JOIN pg_catalog.pg_namespace n ON n.oid = rel.relnamespace
                WHERE n.nspname = split_part(r.item, '.', 1)
                  AND rel.relname = split_part(r.item, '.', 2)
                  AND rel.relkind IN ('r','p'))
        END
    )
$$;

CREATE FUNCTION market.capability_active(t text, wanted text[]) RETURNS boolean
LANGUAGE plpgsql STABLE AS $$
DECLARE
    item text;
    found boolean;
BEGIN
    FOR item IN SELECT unnest(coalesce(wanted,'{}'::text[])) LOOP
        IF item !~ '^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*$' THEN RETURN false; END IF;
        EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I.%I WHERE tenant = $1)',
                       split_part(item, '.', 1), split_part(item, '.', 2))
        INTO found USING t;
        IF NOT found THEN RETURN false; END IF;
    END LOOP;
    RETURN true;
END $$;

CREATE FUNCTION market.capability_sync(t text, want text) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    kept integer;
BEGIN
    IF want NOT IN ('module','plugin','flag','provider') THEN RETURN 0; END IF;
    DELETE FROM market.tenant_capabilities rec
     WHERE rec.tenant = t AND rec.kind = want
       AND NOT EXISTS (SELECT 1 FROM market.capabilities c
                       WHERE c.kind = want AND c.key = rec.key
                         AND market.capability_backed(c.requires));
    INSERT INTO market.tenant_capabilities (tenant, kind, key, label, enabled)
    SELECT t, c.kind, c.key, c.label,
           market.capability_backed(c.requires) AND market.capability_active(t, c.evidence)
    FROM market.capabilities c
    WHERE c.kind = want AND market.capability_backed(c.requires)
    ON CONFLICT (tenant, kind, key) DO UPDATE SET
        label = EXCLUDED.label, enabled = EXCLUDED.enabled, changed_at = EXCLUDED.changed_at
    WHERE market.tenant_capabilities.label IS DISTINCT FROM EXCLUDED.label
       OR market.tenant_capabilities.enabled IS DISTINCT FROM EXCLUDED.enabled;
    SELECT count(*) INTO kept FROM market.tenant_capabilities
    WHERE tenant = t AND kind = want;
    RETURN kept;
END $$;

INSERT INTO market.capabilities (kind, key, label, requires) VALUES
    ('module','product','Catalog, variants and taxonomy',
        '{market.products,market.variants,market.taxonomy,market.catalog_links}'),
    ('module','pricing','Price lists, rules and preferences',
        '{market.pricelists,market.prices,market.price_rules,market.price_preferences}'),
    ('module','cart','Versioned carts and their lines',
        '{market.carts,market.lines}'),
    ('module','promotion','Campaigns and the rules they carry',
        '{market.campaigns,market.campaign_promotions,market.price_rules}'),
    ('module','customer','Profiles, addresses and groups',
        '{market.customers,market.addresses,market.groups,market.group_members}'),
    ('module','user','The staff directory and its invites',
        '{market.users,market.invites}'),
    ('module','store','Store configuration and locales',
        '{market.stores,market.locales}'),
    ('module','region','Registered regions and priced destinations',
        '{market.regions,market.zones}'),
    ('module','tax','Rate registry and the rates a quote applies',
        '{market.taxrates,market.regions/tax_bps,market.zones/rate}'),
    ('module','order','Orders, drafts, edits, returns and their reasons',
        '{market.orders,market.drafts,market.edits,market.returns,market.reasons}'),
    ('module','fulfillment','Shipping configuration and transfers',
        '{market.shipping_options,market.shipping_profiles,market.shippingtypes,market.shippingtypes/id,market.service_zones,market.transfers}'),
    ('module','inventory','Locations, stock levels and reservations',
        '{market.warehouse,market.locations,market.stock_levels,market.reservations}'),
    ('module','sales-channel','Channels and the products they carry',
        '{market.channels,market.channel_products}'),
    ('module','payment','Collections, sessions, captures, refunds and credit',
        '{market.payment_collections,market.payment_sessions,market.payment_captures,market.refunds,market.credit_accounts,market.credit_activities}'),
    ('module','notification','Queued notifications',
        '{market.notifications}'),
    ('module','audit','Addressable audit trail',
        '{market.audit,market.audit/id}'),
    ('module','event-bus','Transactional outbox',
        '{market.outbox,market.outbox/kind}'),
    ('module','translation','Locale values and their batches',
        '{market.translations,market.locales/locale}'),
    ('module','file','Tenant-scoped text artifacts',
        '{market.artifacts,market.artifacts/media_type}'),
    ('module','link','Membership and association tables',
        '{market.catalog_links,market.channel_products,market.group_members,market.campaign_promotions}');

INSERT INTO market.capabilities (kind, key, label, requires, evidence) VALUES
    ('flag','order_draft_registry','Draft orders are stored and versioned','{market.drafts/subtotal}','{}'),
    ('flag','order_edit_preview','Order edits resolve to a preview','{market.edits/applied_at}','{}'),
    ('flag','order_claim_workflow','Claims move through a versioned lifecycle','{market.claims/status}','{}'),
    ('flag','order_exchange_workflow','Exchanges move through a versioned lifecycle','{market.exchanges/status}','{}'),
    ('flag','payment_capture_records','Captures are recorded against a session','{market.payment_captures/session_id}','{}'),
    ('flag','payment_refund_requests','Refund requests are kept under a captured total','{market.refunds/amount}','{}'),
    ('flag','customer_credit_accounts','Store credit accounts carry a balance','{market.credit_accounts/balance}','{}'),
    ('flag','inventory_location_levels','Stock is held per location','{market.stock_levels/available}','{}'),
    ('flag','inventory_reservation_holds','Reservations are recorded for later release','{market.reservations/quantity}','{}'),
    ('flag','fulfillment_service_zones','Fulfillment sets carry service zones','{market.service_zones/country}','{}'),
    ('flag','product_option_values','Options are derived from stored variants','{market.variants/options}','{}'),
    ('flag','pricing_tax_inclusion','Preferences state whether a price is tax inclusive','{market.price_preferences/tax_included}','{}'),
    ('flag','promotion_campaign_links','Campaigns are linked to their promotions','{market.campaign_promotions/promotion_id}','{}'),
    ('flag','translation_batch_writes','Translations are written in batches','{market.translations/value}','{}'),
    ('flag','tax_rate_registry','Tax rates are registered per destination','{market.taxrates/rate}','{}'),
    ('flag','audit_trail_identity','Audit entries are addressable by id','{market.audit/id}','{}'),
    ('flag','file_artifact_storage','Artifacts are stored with a media type','{market.artifacts/media_type}','{}'),
    ('flag','store_command_replay','Replayed commands are recognised by fingerprint','{critical.commands/semantic_version}','{}'),
    ('flag','store_outbox_journal','Outbox rows are journaled with the order','{market.outbox/kind}','{}'),
    ('flag','user_invite_roles','Invites carry the role they grant','{market.invites/role}','{}'),
    ('flag','link_catalog_memberships','Products are linked to taxonomy rows','{market.catalog_links/taxonomy_id}','{}'),
    ('flag','tax_zones_configured','This tenant prices tax for a destination','{market.zones/rate}','{market.zones}'),
    ('flag','region_registry_active','This tenant registered a region','{market.regions/tax_bps}','{market.regions}');

INSERT INTO market.capabilities (kind, key, label, requires, evidence) VALUES
    ('provider','tp_system','System Tax Provider',
        '{market.taxrates/rate,market.zones/rate,market.regions/tax_bps}','{market.zones}');
