ALTER TABLE market.stock_levels ADD COLUMN checkout_reserved numeric NOT NULL DEFAULT 0
    CHECK (checkout_reserved BETWEEN 0 AND reserved);
DO $$
DECLARE old_bound name;
BEGIN
    SELECT conname INTO STRICT old_bound FROM pg_constraint
    WHERE conrelid='market.stock_levels'::regclass AND contype='c'
        AND pg_get_constraintdef(oid) LIKE '%available%1000000000%reserved%';
    EXECUTE format('ALTER TABLE market.stock_levels DROP CONSTRAINT %I',old_bound);
END $$;
ALTER TABLE market.stock_levels ADD CONSTRAINT level_balance
    CHECK (available BETWEEN -checkout_reserved AND 1000000000 AND reserved BETWEEN 0 AND 1000000000);
CREATE TABLE market.checkout_holds (
    tenant text NOT NULL,
    id text NOT NULL DEFAULT 'res_'||replace(gen_random_uuid()::text,'-',''),
    cart_id text NOT NULL,
    line_id text NOT NULL,
    product_id text NOT NULL,
    location_id text NOT NULL,
    quantity numeric NOT NULL CHECK (quantity>0),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY(tenant,id),
    UNIQUE(tenant,cart_id,line_id,product_id,location_id),
    FOREIGN KEY(tenant,product_id,location_id) REFERENCES market.stock_levels(tenant,product,location),
    FOREIGN KEY(tenant,cart_id) REFERENCES market.carts(tenant,id)
);
CREATE INDEX holds_level ON market.checkout_holds(tenant,product_id,location_id);

CREATE FUNCTION market.allocate_components(t text, cart text) RETURNS boolean
LANGUAGE plpgsql AS $$
DECLARE
    demand record;
    level record;
    fallback text;
    remaining numeric;
    units numeric;
BEGIN
    PERFORM v.id FROM market.variants v JOIN market.lines l
        ON l.tenant=v.tenant AND l.variant_id=v.id
        WHERE l.tenant=t AND l.cart_id=cart ORDER BY v.id FOR UPDATE OF v;
    FOR demand IN
        SELECT l.id AS line_id,i.inventory_item_id AS item,l.quantity*i.required_quantity AS needed,
               c.sales_channel_id AS channel,v.allow_backorder
        FROM market.lines l JOIN market.carts c ON c.tenant=l.tenant AND c.id=l.cart_id
        JOIN market.variant_inventory i ON i.tenant=l.tenant AND i.variant_id=l.variant_id
        JOIN market.variants v ON v.tenant=l.tenant AND v.id=l.variant_id
        JOIN market.products p ON p.tenant=l.tenant AND p.id=l.product_id
        WHERE l.tenant=t AND l.cart_id=cart AND p.manage_inventory
        ORDER BY i.inventory_item_id,v.allow_backorder,l.id
    LOOP
        remaining := demand.needed;
        fallback := NULL;
        FOR level IN
            SELECT s.id,s.location,s.available,s.reserved FROM market.stock_levels s
            WHERE s.tenant=t AND s.product=demand.item AND (s.available>0 OR demand.allow_backorder)
              AND (demand.channel IS NULL OR EXISTS (
                  SELECT FROM market.location_sales_channels lc WHERE lc.tenant=t
                  AND lc.location_id=s.location AND lc.channel_id=demand.channel))
            ORDER BY s.location FOR UPDATE OF s
        LOOP
            fallback := COALESCE(fallback,level.location);
            units := least(remaining,level.available,1000000000-level.reserved);
            IF units<=0 THEN CONTINUE; END IF;
            UPDATE market.stock_levels SET available=available-units,reserved=reserved+units,checkout_reserved=checkout_reserved+units
                WHERE tenant=t AND id=level.id;
            INSERT INTO market.checkout_holds(tenant,cart_id,line_id,product_id,location_id,quantity)
                VALUES(t,cart,demand.line_id,demand.item,level.location,units);
            remaining := remaining-units;
            EXIT WHEN remaining=0;
        END LOOP;
        IF remaining>0 THEN
            IF NOT demand.allow_backorder OR fallback IS NULL THEN RETURN false; END IF;
            UPDATE market.stock_levels SET available=available-remaining,reserved=reserved+remaining,
                checkout_reserved=checkout_reserved+remaining
            WHERE tenant=t AND product=demand.item AND location=fallback AND reserved+remaining<=1000000000;
            IF NOT FOUND THEN RETURN false; END IF;
            INSERT INTO market.checkout_holds(tenant,cart_id,line_id,product_id,location_id,quantity)
                VALUES(t,cart,demand.line_id,demand.item,fallback,remaining)
            ON CONFLICT (tenant,cart_id,line_id,product_id,location_id)
                DO UPDATE SET quantity=market.checkout_holds.quantity+excluded.quantity;
        END IF;
    END LOOP;
    RETURN true;
END $$;

CREATE FUNCTION market.finish_holds() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    allocation record;
BEGIN
    FOR allocation IN
        SELECT product_id,location_id,sum(quantity) AS qty FROM market.checkout_holds
        WHERE tenant=NEW.tenant AND cart_id=NEW.id
        GROUP BY product_id,location_id ORDER BY product_id,location_id
    LOOP
        UPDATE market.stock_levels SET reserved=reserved-allocation.qty,checkout_reserved=checkout_reserved-allocation.qty,
            available=greatest(available+CASE WHEN NEW.status='cancelled' THEN allocation.qty ELSE 0 END,
                -(checkout_reserved-allocation.qty))
        WHERE tenant=NEW.tenant AND product=allocation.product_id AND location=allocation.location_id
            AND checkout_reserved>=allocation.qty;
        IF NOT FOUND THEN RAISE EXCEPTION 'Missing reserved stock'; END IF;
    END LOOP;
    DELETE FROM market.checkout_holds WHERE tenant=NEW.tenant AND cart_id=NEW.id;
    RETURN NEW;
END $$;
CREATE TRIGGER finish_checkout_holds AFTER UPDATE OF status ON market.orders
FOR EACH ROW WHEN (OLD.status='placed' AND NEW.status IN ('cancelled','shipped'))
EXECUTE FUNCTION market.finish_holds();

CREATE VIEW market.reservation_documents AS
SELECT tenant,id,jsonb_build_object('id',id,'product_id',product_id,'quantity',quantity,'created_at',created_at) AS document
FROM market.reservations
UNION ALL
SELECT h.tenant,h.id,jsonb_build_object('id',h.id,'line_item_id',h.line_id,'location_id',h.location_id,
    'inventory_item_id',h.product_id,'quantity',h.quantity,'created_at',h.created_at,
    'inventory_item',jsonb_build_object('id',h.product_id,'sku',h.product_id,'unit_of_measure',item.unit_of_measure,
        'reserved_quantity',totals.held,'stocked_quantity',totals.stocked))
FROM market.checkout_holds h JOIN market.products item ON item.tenant=h.tenant AND item.id=h.product_id CROSS JOIN LATERAL (
    SELECT sum(reserved) AS held,sum(available+reserved) AS stocked
    FROM market.stock_levels s WHERE s.tenant=h.tenant AND s.product=h.product_id
) totals;


CREATE FUNCTION market.components_available(t text, cart text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT NOT EXISTS (
        SELECT FROM (
            SELECT i.inventory_item_id AS item,c.sales_channel_id AS channel,
                   sum(l.quantity*i.required_quantity) AS needed
            FROM market.lines l JOIN market.carts c ON c.tenant=l.tenant AND c.id=l.cart_id
            JOIN market.variant_inventory i ON i.tenant=l.tenant AND i.variant_id=l.variant_id
            JOIN market.variants v ON v.tenant=l.tenant AND v.id=l.variant_id
            JOIN market.products p ON p.tenant=l.tenant AND p.id=l.product_id
            WHERE l.tenant=t AND l.cart_id=cart AND p.manage_inventory
                AND NOT v.allow_backorder
            GROUP BY i.inventory_item_id,c.sales_channel_id
        ) demand WHERE demand.needed>COALESCE((
            SELECT sum(greatest(0,least(s.available,1000000000-s.reserved))) FROM market.stock_levels s
            WHERE s.tenant=t AND s.product=demand.item AND (demand.channel IS NULL OR EXISTS (
                SELECT FROM market.location_sales_channels lc WHERE lc.tenant=t
                AND lc.location_id=s.location AND lc.channel_id=demand.channel))
        ),0)
    )
$$;
