-- The HTTP response reads the quote snapshot. A missing Medusa adjustment
-- could therefore leave the response correct while breaking ledger consumers.
DO $$
DECLARE
    persisted record;
BEGIN
    SELECT i.quantity * i.unit_price AS gross, a.amount AS goods_saving,
           tax.rate, m.amount AS freight, d.amount AS freight_saving,
           (s.totals->>'current_order_total')::numeric AS total
    INTO STRICT persisted
    FROM public."order" o
    JOIN public.order_summary s ON s.order_id=o.id AND s.version=o.version
    JOIN public.order_item i ON i.order_id=o.id AND i.version=o.version
    JOIN public.order_line_item_adjustment a ON a.item_id=i.item_id AND a.deleted_at IS NULL
    JOIN public.order_line_item_tax_line tax ON tax.item_id=i.item_id AND tax.deleted_at IS NULL
    JOIN public.order_shipping ship ON ship.order_id=o.id AND ship.version=o.version
    JOIN public.order_shipping_method m ON m.id=ship.shipping_method_id
    JOIN public.order_shipping_method_adjustment d ON d.shipping_method_id=m.id AND d.deleted_at IS NULL
    WHERE o.currency_code='cad' AND o.metadata->>'tenant'='demo'
      AND a.code='CAD-GOODS' AND d.code='CAD-DELIVERY'
      AND m.shipping_option_id='checkout-cad-ground'
      AND a.promotion_id IS NOT NULL AND d.promotion_id IS NOT NULL;

    IF (persisted.gross, persisted.goods_saving, persisted.rate, persisted.freight,
        persisted.freight_saving, persisted.total)
        IS DISTINCT FROM (13.57, 1.57, 5::numeric, 4.51, 0.51, 16.60)
    THEN RAISE EXCEPTION 'CAD order adjustments do not reconcile with order summary: %', persisted;
    END IF;
END $$;
\echo Verified CAD order lines, tax, delivery adjustments and summary after retiring offers

DO $$
DECLARE
    inclusive boolean;
BEGIN
    SELECT line.is_tax_inclusive INTO STRICT inclusive
    FROM public."order" o
    JOIN public.order_item item ON item.order_id=o.id AND item.version=o.version AND item.deleted_at IS NULL
    JOIN public.order_line_item line ON line.id=item.item_id AND line.deleted_at IS NULL
    WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = 'demo'
      AND line.product_id = shop.pid('demo', 'checkout-inclusive-item');

    IF inclusive IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Order line did not retain the accepted tax inclusion flag';
    END IF;
END $$;
\echo Verified order line tax inclusion after retiring the price preference
