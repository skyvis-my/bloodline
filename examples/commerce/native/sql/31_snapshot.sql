CREATE FUNCTION shop.order_items(rid text) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $$
DECLARE
    order_total numeric;
BEGIN
    SELECT (o.metadata -> 'quote' ->> 'total')::numeric / 100 INTO STRICT order_total
    FROM public."order" AS o
    WHERE o.id = rid AND o.deleted_at IS NULL;

    IF order_total IS NULL THEN
        RAISE EXCEPTION 'Missing quote total for order summary';
    END IF;

    INSERT INTO public.order_line_item (
        id, title, subtitle, thumbnail, variant_id, product_id, product_title,
        product_description, product_subtitle, product_type, product_collection,
        product_handle, variant_sku, variant_barcode, variant_title, variant_option_values,
        requires_shipping, is_discountable, is_tax_inclusive, compare_at_unit_price,
        raw_compare_at_unit_price, unit_price, raw_unit_price, metadata,
        is_custom_price, product_type_id, is_giftcard
    )
    SELECT 'line_' || c.id, c.title, c.subtitle, c.thumbnail, c.variant_id,
           c.product_id, c.product_title, c.product_description, c.product_subtitle,
           c.product_type, c.product_collection, c.product_handle, c.variant_sku,
           c.variant_barcode, c.variant_title, c.variant_option_values, c.requires_shipping,
           c.is_discountable, c.is_tax_inclusive, c.compare_at_unit_price,
           c.raw_compare_at_unit_price, c.unit_price, c.raw_unit_price, c.metadata,
           c.is_custom_price, c.product_type_id, c.is_giftcard
    FROM public.cart_line_item AS c
    WHERE c.cart_id = rid AND c.deleted_at IS NULL;

    INSERT INTO public.order_item (
        id, order_id, version, item_id, quantity, raw_quantity,
        unit_price, raw_unit_price, compare_at_unit_price, raw_compare_at_unit_price,
        fulfilled_quantity, shipped_quantity, return_requested_quantity,
        return_received_quantity, return_dismissed_quantity, written_off_quantity
    )
    SELECT 'item_' || c.id, rid, 1, 'line_' || c.id, c.quantity, shop.raw(c.quantity),
           c.unit_price, c.raw_unit_price, c.compare_at_unit_price, c.raw_compare_at_unit_price,
           0, 0, 0, 0, 0, 0
    FROM public.cart_line_item AS c
    WHERE c.cart_id = rid AND c.deleted_at IS NULL;

    -- The foreign keys reference each other, so link totals after both inserts.
    UPDATE public.order_line_item AS line
    SET totals_id = item.id
    FROM public.order_item AS item
    WHERE item.order_id = rid AND item.version = 1 AND line.id = item.item_id;

    INSERT INTO public.order_summary (id, order_id, version, totals)
    VALUES ('ordsum_' || rid, rid, 1, shop.summary(order_total, 0, 0));

    PERFORM shop.charges(rid);
END;
$$;
