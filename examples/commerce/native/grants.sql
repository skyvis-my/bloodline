BEGIN;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
GRANT USAGE ON SCHEMA public, shop TO shop;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA shop TO shop;

GRANT SELECT, INSERT ON public.product, public.product_variant,
    public.product_variant_price_set, public.product_variant_inventory_item,
    public.price_set, public.price, public.inventory_item, public.inventory_level TO shop;
GRANT SELECT ON public.image TO shop;
GRANT UPDATE (stocked_quantity, raw_stocked_quantity, updated_at) ON public.inventory_level TO shop;
GRANT UPDATE (amount, raw_amount, updated_at) ON public.price TO shop;

-- The tax-line upsert needs read access to every column its ON CONFLICT branch assigns,
-- which PostgreSQL checks even when the statement inserts no rows.
GRANT SELECT (id, item_id, tax_rate_id, code, deleted_at, metadata, rate, data, provider_id, updated_at)
    ON public.cart_line_item_tax_line TO shop;
GRANT INSERT (id, item_id, tax_rate_id, code, rate, provider_id, data, metadata)
    ON public.cart_line_item_tax_line TO shop;
GRANT UPDATE (tax_rate_id, code, rate, provider_id, data, metadata, updated_at)
    ON public.cart_line_item_tax_line TO shop;
-- shop.cart_provider_data gates provider payloads on the Medusa provider row, so the store role
-- reads installed state without depending on an admin lane grant.
GRANT SELECT ON public.tax_provider TO shop;
GRANT SELECT, INSERT ON public.cart TO shop;
GRANT SELECT, INSERT, DELETE ON public.cart_line_item TO shop;
GRANT UPDATE (metadata, email, completed_at, updated_at) ON public.cart TO shop;
GRANT UPDATE (quantity, unit_price, raw_unit_price, is_tax_inclusive, updated_at) ON public.cart_line_item TO shop;

GRANT SELECT, INSERT ON public."order", public.order_item, public.order_line_item,
    public.order_payment_collection, public.order_summary TO shop;
GRANT INSERT ON public.order_cart, public.order_line_item_adjustment,
    public.order_line_item_tax_line, public.order_shipping_method, public.order_shipping,
    public.order_shipping_method_adjustment,
    public.order_transaction TO shop;
GRANT UPDATE (status, metadata, canceled_at, updated_at) ON public."order" TO shop;
GRANT UPDATE (totals_id) ON public.order_line_item TO shop;
GRANT UPDATE (totals, updated_at) ON public.order_summary TO shop;
GRANT USAGE ON SEQUENCE public.order_display_id_seq TO shop;

GRANT SELECT, INSERT ON public.cart_payment_collection, public.payment_collection,
    public.payment_session, public.payment, public.capture, public.refund TO shop;
GRANT UPDATE (status, authorized_at, updated_at, deleted_at) ON public.payment_session TO shop;
GRANT UPDATE (status, authorized_amount, raw_authorized_amount, captured_amount,
    raw_captured_amount, refunded_amount, raw_refunded_amount, completed_at, updated_at)
    ON public.payment_collection TO shop;

GRANT SELECT, INSERT ON public.fulfillment TO shop;
GRANT INSERT ON public.fulfillment_item, public.order_fulfillment TO shop;
GRANT UPDATE (delivered_at, updated_at) ON public.fulfillment TO shop;
GRANT UPDATE (fulfilled_quantity, raw_fulfilled_quantity, shipped_quantity,
    raw_shipped_quantity, delivered_quantity, raw_delivered_quantity, updated_at) ON public.order_item TO shop;

GRANT SELECT ("to", channel, resource_type, deleted_at, data, resource_id, trigger_type, created_at),
    INSERT (id, "to", channel, trigger_type, resource_id, resource_type, data) ON public.notification TO shop;

COMMIT;

GRANT SELECT, INSERT ON public.customer, public.customer_address, public.cart_address TO shop;
GRANT UPDATE (company_name, first_name, last_name, phone, metadata, updated_at) ON public.customer TO shop;
GRANT UPDATE (address_name, company, first_name, last_name, address_1, address_2, city, province,
    postal_code, country_code, phone, metadata, is_default_billing, is_default_shipping, updated_at,
    deleted_at) ON public.customer_address TO shop;
GRANT UPDATE (company,first_name,last_name,address_1,address_2,city,country_code,province,
    postal_code,phone,metadata,updated_at) ON public.cart_address TO shop;
GRANT UPDATE (shipping_address_id,billing_address_id,customer_id) ON public.cart TO shop;
GRANT UPDATE (customer_id) ON public."order" TO shop;
GRANT UPDATE (data) ON public.payment_session TO shop;
GRANT SELECT ON public.region, public.region_country, public.region_payment_provider,
    public.payment_provider, public.product_category, public.product_collection, public.product_tag,
    public.product_type, public.product_category_product, public.product_tags,
    public.currency, public.locale, public.store, public.store_currency, public.store_locale,
    public.product_option, public.product_option_value, public.product_product_option,
    public.product_product_option_value, public.return_reason TO shop;
GRANT SELECT, INSERT ON public.return TO shop;
GRANT UPDATE (metadata, updated_at) ON public.return TO shop;
GRANT INSERT ON public.return_item TO shop;
GRANT UPDATE (return_requested_quantity, raw_return_requested_quantity) ON public.order_item TO shop;
GRANT USAGE ON SEQUENCE public.return_display_id_seq TO shop;
