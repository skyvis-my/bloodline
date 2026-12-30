
SET search_path = market, pg_catalog;

CREATE TABLE market.fulfillments (
    tenant       text   NOT NULL,
    id           text   NOT NULL,
    order_id     text   NOT NULL,
    location_id  text   NOT NULL,
    provider_id  text   NOT NULL,
    status       text   NOT NULL DEFAULT 'pending'
               CHECK (status IN ('pending','shipped','delivered','cancelled')),
    items        jsonb  NOT NULL CHECK (jsonb_typeof(items) = 'array'
               AND jsonb_array_length(items) BETWEEN 1 AND 20),
    shipments    jsonb  NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(shipments) = 'array'
               AND jsonb_array_length(shipments) BETWEEN 0 AND 20),
    created_by   text   NOT NULL,
    shipped_by   text,
    delivered_by text,
    canceled_by  text,
    version      bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at   timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    shipped_at   timestamptz,
    delivered_at timestamptz,
    canceled_at  timestamptz,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(location_id) <> '' AND btrim(provider_id) <> ''
        AND btrim(created_by) <> ''),
    CHECK (octet_length(location_id) <= 64 AND octet_length(provider_id) <= 64),
    CHECK (id COLLATE "C" ~ '^fulfil_[0-9a-f]{32}\Z'),
    CHECK (CASE status
        WHEN 'pending' THEN shipped_at IS NULL AND delivered_at IS NULL AND canceled_at IS NULL
        WHEN 'shipped' THEN shipped_at IS NOT NULL AND delivered_at IS NULL AND canceled_at IS NULL
        WHEN 'delivered' THEN shipped_at IS NOT NULL AND delivered_at IS NOT NULL AND canceled_at IS NULL
        ELSE canceled_at IS NOT NULL AND shipped_at IS NULL AND delivered_at IS NULL END)
);

CREATE INDEX fulfillments_order_idx ON market.fulfillments (tenant, order_id, status);

CREATE FUNCTION market.fulfillment_options(t text, oid text, items jsonb, loc text, prov text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    ord record;
    site record;
    line jsonb;
    bought bigint;
    still bigint;
    asked bigint;
BEGIN
    IF COALESCE(jsonb_typeof(items),'') <> 'array'
       OR COALESCE(jsonb_array_length(items),0) NOT BETWEEN 1 AND 20 THEN
        RETURN 'invalid';
    END IF;
    SELECT status INTO ord FROM market.orders WHERE tenant = t AND id = oid FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF ord.status NOT IN ('placed','shipped') THEN RETURN 'conflict'; END IF;
    SELECT is_enabled INTO site FROM market.fulfillment_providers WHERE tenant = t AND id = prov;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF NOT site.is_enabled THEN RETURN 'conflict'; END IF;
    IF NOT EXISTS (SELECT FROM market.locations WHERE tenant = t AND id = loc) THEN
        RETURN 'missing';
    END IF;
    IF NOT EXISTS (SELECT FROM market.location_fulfillment_providers
                   WHERE tenant = t AND location_id = loc AND provider_id = prov) THEN
        RETURN 'conflict';
    END IF;
    FOR line IN SELECT value FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(line) <> 'object'
           OR COALESCE(jsonb_typeof(line->'item_id'),'') <> 'string'
           OR octet_length(line->>'item_id') NOT BETWEEN 1 AND 64
           OR COALESCE(jsonb_typeof(line->'quantity'),'') <> 'number'
           OR COALESCE((line->'quantity')::text,'') !~ '^[1-9][0-9]?\Z' THEN RETURN 'invalid';
        END IF;
        SELECT (item->>'quantity')::bigint INTO bought
        FROM market.orders o, jsonb_array_elements(o.items) item
        WHERE o.tenant = t AND o.id = oid AND item->>'product_id' = line->>'item_id';
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        SELECT coalesce(sum((held->>'quantity')::bigint), 0) INTO still
        FROM market.fulfillments f, jsonb_array_elements(f.items) held
        WHERE f.tenant = t AND f.order_id = oid AND f.status <> 'cancelled'
          AND held->>'item_id' = line->>'item_id';
        asked := (line->'quantity')::text::bigint;
        IF still + asked > bought THEN RETURN 'conflict'; END IF;
    END LOOP;
    RETURN 'ok';
END $$;

CREATE FUNCTION market.stamp_fulfillment() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    CASE NEW.status
        WHEN 'cancelled' THEN NEW.canceled_at := CURRENT_TIMESTAMP;
        WHEN 'shipped' THEN NEW.shipped_at := CURRENT_TIMESTAMP;
        WHEN 'delivered' THEN NEW.delivered_at := CURRENT_TIMESTAMP;
        ELSE NULL;
    END CASE;
    RETURN NEW;
END $$;
CREATE TRIGGER stamp_fulfillment BEFORE UPDATE OF status ON market.fulfillments
FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
EXECUTE FUNCTION market.stamp_fulfillment();
