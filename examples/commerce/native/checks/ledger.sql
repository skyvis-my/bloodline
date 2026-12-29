-- Run after the native checkout study on a freshly seeded database.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
DECLARE
    expected record;
    checkout critical.commands%ROWTYPE;
BEGIN
    IF to_regnamespace('market') IS NOT NULL THEN
        RAISE EXCEPTION 'Native checkout installed the market schema';
    END IF;

    IF (SELECT last_value FROM shop.placements) <> 4 THEN
        RAISE EXCEPTION 'Expected one failed placement insert and three committed inserts';
    END IF;

    IF (SELECT count(*) FROM critical.commands WHERE operation = 'checkout') <> 3
       OR (SELECT count(DISTINCT resource) FROM critical.commands WHERE operation = 'checkout') <> 3
       OR (SELECT count(*) FROM critical.journal WHERE operation = 'checkout') <> 3
       OR (SELECT count(*) FROM critical.evidence e JOIN critical.commands c USING (command_id)
           WHERE c.operation = 'checkout') <> 3
       OR (SELECT count(*) FROM public."order") <> 3
       OR (SELECT count(*) FROM public.cart WHERE completed_at IS NOT NULL) <> 3
       OR (SELECT count(*) FROM public.order_cart) <> 3
       OR (SELECT count(*) FROM public.order_item) <> 3
       OR (SELECT count(*) FROM public.order_line_item) <> 3 THEN
        RAISE EXCEPTION 'Expected three checkouts with matching orders, cart completions and evidence';
    END IF;

    FOR expected IN
        SELECT * FROM (VALUES
            ('place-tea', NULL, 'delivered', 'completed', 'tea', 'Tea', 2, 12, 240, 108, 2568, 'SAVE10'),
            ('recover-tea', NULL, 'placed', 'pending', 'tea', 'Tea', 2, 12, 240, 108, 2568, 'SAVE10'),
            ('last-a', 'last-b', 'cancelled', 'canceled', 'mug', 'Mug', 1, 8, 0, 40, 1140, '')
        ) AS cases(request_key, alternate_key, storefront_status, order_status, product_id,
                   title, quantity, unit_price, discount, tax, total, coupon)
    LOOP
        SELECT * INTO STRICT checkout
        FROM critical.commands c
        WHERE c.tenant = 'demo' AND c.subject = 'alice' AND c.operation = 'checkout'
          AND c.expected = 3 AND c.request_key IN (expected.request_key, expected.alternate_key);

        IF NOT EXISTS (
            SELECT FROM critical.journal j
            WHERE (j.command_id, j.tenant, j.subject, j.operation, j.resource) =
                (checkout.command_id, checkout.tenant, checkout.subject, checkout.operation, checkout.resource)
        ) OR NOT EXISTS (
            SELECT FROM critical.evidence e
            WHERE (e.command_id, e.tenant, e.actor) = (checkout.command_id, checkout.tenant, checkout.subject)
              AND e.field = 'completed' AND e.before_value = 'false'::jsonb AND e.after_value = 'true'::jsonb
              AND e.reason = 'checkout' AND e.correlation = 'command-' || checkout.command_id
        ) THEN
            RAISE EXCEPTION 'Journal or completion evidence mismatch for %', checkout.request_key;
        END IF;

        IF NOT EXISTS (
            SELECT FROM public."order" o
            JOIN public.order_cart link ON link.order_id = o.id
            JOIN public.cart c ON c.id = link.cart_id
            WHERE o.id = checkout.resource AND c.id = checkout.resource
              AND o.deleted_at IS NULL AND c.deleted_at IS NULL AND link.deleted_at IS NULL
              AND NOT o.is_draft_order AND c.completed_at IS NOT NULL
              AND o.status::text = expected.order_status AND o.metadata->>'status' = expected.storefront_status
              AND (o.canceled_at IS NOT NULL) = (expected.order_status = 'canceled')
              AND o.currency_code = 'usd' AND c.currency_code = 'usd'
              AND c.metadata @> jsonb_build_object('tenant', checkout.tenant, 'subject', checkout.subject,
                                                    'version', checkout.expected + 1)
              AND o.metadata @> jsonb_build_object('tenant', checkout.tenant, 'subject', checkout.subject)
              AND o.metadata->'quote' = c.metadata->'quote'
              AND o.metadata->'quote' = jsonb_build_object(
                  'subtotal', expected.unit_price * expected.quantity * 100, 'discount', expected.discount,
                  'tax', expected.tax, 'shipping', 300, 'total', expected.total, 'currency', 'usd',
                  'delivery', 'ground')
              AND o.metadata->'details' = c.metadata->'details'
              AND o.metadata->'details' @> jsonb_build_object(
                  'email', 'alice@example.test', 'country', 'us', 'address', '1 Main St', 'coupon', expected.coupon)
        ) THEN
            RAISE EXCEPTION 'Order status, quote or completed cart mismatch for %', checkout.request_key;
        END IF;

        IF NOT EXISTS (
            SELECT FROM public.order_item item
            JOIN public.order_line_item line ON line.id = item.item_id AND line.totals_id = item.id
            JOIN public.cart_line_item cart_line
              ON cart_line.cart_id = item.order_id AND cart_line.variant_id = line.variant_id
            WHERE item.order_id = checkout.resource AND item.version = 1
              AND item.deleted_at IS NULL AND line.deleted_at IS NULL AND cart_line.deleted_at IS NULL
              AND line.product_id = expected.product_id AND cart_line.product_id = expected.product_id
              AND line.variant_id = 'variant_' || expected.product_id AND line.title = expected.title
              AND item.quantity = expected.quantity AND cart_line.quantity = expected.quantity
              AND item.unit_price = expected.unit_price AND line.unit_price = expected.unit_price
              AND cart_line.unit_price = expected.unit_price
        ) THEN
            RAISE EXCEPTION 'Order line snapshot mismatch for %', checkout.request_key;
        END IF;
    END LOOP;

    FOR expected IN
        SELECT * FROM (VALUES
            ('demo', 'tea', 'tea', 101), ('demo', 'mug', 'mug', 1),
            ('second', 'tea', 'second:tea', 5), ('demo', 'quote-tea', 'quote-tea', 5)
        ) AS stock(tenant, external_id, product_id, quantity)
    LOOP
        IF NOT EXISTS (
            SELECT FROM public.product p
            JOIN public.product_variant v ON v.product_id = p.id
            JOIN public.product_variant_inventory_item vi ON vi.variant_id = v.id
            JOIN public.inventory_level l ON l.inventory_item_id = vi.inventory_item_id
            WHERE p.id = expected.product_id AND v.id = 'variant_' || p.id
              AND l.id = 'ilevel_' || p.id AND l.inventory_item_id = 'iitem_' || p.id
              AND p.metadata @> jsonb_build_object('tenant', expected.tenant, 'external_id', expected.external_id)
              AND p.deleted_at IS NULL AND v.deleted_at IS NULL AND vi.deleted_at IS NULL AND l.deleted_at IS NULL
              AND l.stocked_quantity = expected.quantity AND l.reserved_quantity = 0
              AND l.raw_stocked_quantity = jsonb_build_object('value', expected.quantity::text, 'precision', 20)
        ) THEN
            RAISE EXCEPTION 'Inventory mismatch for %/%', expected.tenant, expected.external_id;
        END IF;
    END LOOP;

    RAISE NOTICE 'Verified three native checkout records, their orders and tenant-scoped inventory';
END $$;

COMMIT;
