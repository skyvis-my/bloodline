-- Catch only expected refusals. PostgreSQL rolls the function's work back
-- before returning a refusal. Critical then rolls back the reserved receipt.
CREATE FUNCTION shop.request_result(t text, who text, rid text, action text, payload text, sub_id text, privileged boolean,
    OUT document text, OUT pending boolean)
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    body jsonb;
    result jsonb;
BEGIN
    pending := false;
    IF json_typeof(payload::json) IS DISTINCT FROM 'object' OR NOT critical.unique_fields(payload::json) THEN
        document := '400'; RETURN;
    END IF;
    body := payload::jsonb;
    IF body ?| ARRAY['admin','storefront','line_id','session_id'] THEN document := '400'; RETURN; END IF;
    IF action IN ('order_get','order_list') AND privileged THEN body := body || '{"admin":true}'; END IF;
    IF action IN ('product_get','product_list') AND privileged THEN body := body || '{"storefront":false}'; END IF;
    IF action IN ('edit_line','delete_line') THEN body := body || jsonb_build_object('line_id',sub_id); END IF;
    IF action = 'session_update' THEN body := body || jsonb_build_object('session_id',sub_id); END IF;
    CASE action
        WHEN 'product_list' THEN result := shop.product_list(t,who,rid,body);
        WHEN 'product_get' THEN result := shop.product_get(t,who,rid,body);
        WHEN 'publish' THEN result := shop.publish(t,who,rid,body);
        WHEN 'restock' THEN result := shop.restock(t,who,rid,body);
        WHEN 'reprice' THEN result := shop.catalog_edit(t,who,rid,body);
        WHEN 'cart_create' THEN result := shop.cart_create(t,who,rid,body);
        WHEN 'cart_get' THEN result := shop.cart_get(t,who,rid,body);
        WHEN 'add_line' THEN result := shop.add_line(t,who,rid,body);
        WHEN 'edit_line' THEN result := shop.edit_line(t,who,rid,body);
        WHEN 'delete_line' THEN result := shop.delete_line(t,who,rid,body);
        WHEN 'quote' THEN result := shop.quote(t,who,rid,body);
        WHEN 'checkout' THEN result := shop.checkout(t,who,rid,body);
        WHEN 'order_get' THEN result := shop.order_get(t,who,rid,body);
        WHEN 'order_list' THEN result := shop.order_list(t,who,rid,body);
        WHEN 'collection' THEN result := shop.collection(t,who,rid,body);
        WHEN 'session' THEN result := shop.session(t,who,rid,body);
        WHEN 'payment_get' THEN result := shop.payment_get(t,who,rid,body);
        WHEN 'capture' THEN SELECT * INTO STRICT result, pending FROM shop.capture(t,who,rid,body);
        WHEN 'refund' THEN SELECT * INTO STRICT result, pending FROM shop.refund(t,who,rid,body);
        WHEN 'fulfill' THEN result := shop.fulfill(t,who,rid,body);
        WHEN 'events' THEN result := shop.events(t,who,rid,body);
        WHEN 'customer_get' THEN result := shop.customer_get(t,who,rid,body);
        WHEN 'customer_update' THEN result := shop.customer_update(t,who,rid,body);
        WHEN 'customer_register' THEN result := shop.customer_register(t,who,rid,body);
        WHEN 'address_list' THEN result := shop.address_list(t,who,rid,body);
        WHEN 'address_get' THEN result := shop.address_get(t,who,rid,body);
        WHEN 'address_create' THEN result := shop.address_create(t,who,rid,body);
        WHEN 'address_update' THEN result := shop.address_update(t,who,rid,body);
        WHEN 'address_delete' THEN result := shop.address_delete(t,who,rid,body);
        WHEN 'variants' THEN result := shop.variants(t,who,rid,body);
        WHEN 'variant_list' THEN result := shop.variant_list(t,who,rid,body);
        WHEN 'variant_get' THEN result := shop.variant_get(t,who,rid,body);
        WHEN 'region_list' THEN result := shop.region_list(t,who,rid,body);
        WHEN 'region_get' THEN result := shop.region_get(t,who,rid,body);
        WHEN 'provider_list' THEN result := shop.provider_list(t,who,rid,body);
        WHEN 'return_create' THEN result := shop.return_create(t,who,rid,body);
        WHEN 'return_approve' THEN result := shop.return_approve(t,who,rid,body);
        WHEN 'return_list_reason' THEN result := shop.return_list_reason(t,who,rid,body);
        WHEN 'return_get_reason' THEN result := shop.return_get_reason(t,who,rid,body);
        WHEN 'category_list' THEN result := shop.category_list(t,who,rid,body);
        WHEN 'category_get' THEN result := shop.category_get(t,who,rid,body);
        WHEN 'collection_list' THEN result := shop.collection_list(t,who,rid,body);
        WHEN 'collection_get' THEN result := shop.collection_get(t,who,rid,body);
        WHEN 'tag_list' THEN result := shop.tag_list(t,who,rid,body);
        WHEN 'tag_get' THEN result := shop.tag_get(t,who,rid,body);
        WHEN 'type_list' THEN result := shop.type_list(t,who,rid,body);
        WHEN 'type_get' THEN result := shop.type_get(t,who,rid,body);
        WHEN 'contact' THEN result := shop.contact(t,who,rid,body);
        WHEN 'link_customer' THEN result := shop.link_customer(t,who,rid,body);
        WHEN 'delivery_select' THEN result := shop.delivery_select(t,who,rid,body);
        WHEN 'delivery_taxes' THEN result := shop.delivery_taxes(t,who,rid,body);
        WHEN 'delivery_add' THEN result := shop.delivery_add(t,who,rid,body);
        WHEN 'delivery_clear' THEN result := shop.delivery_clear(t,who,rid,body);
        WHEN 'options_list' THEN result := shop.options_list(t,who,rid,body);
        WHEN 'calculate' THEN result := shop.calculate(t,who,rid,body);
        WHEN 'transfer_request' THEN result := shop.transfer_request(t,who,rid,body);
        WHEN 'transfer_accept' THEN result := shop.transfer_accept(t,who,rid,body);
        WHEN 'transfer_decline' THEN result := shop.transfer_decline(t,who,rid,body);
        WHEN 'transfer_cancel' THEN result := shop.transfer_cancel(t,who,rid,body);
        WHEN 'currency_list' THEN result := shop.currency_list(t,who,rid,body);
        WHEN 'currency_get' THEN result := shop.currency_get(t,who,rid,body);
        WHEN 'locale_list' THEN result := shop.locale_list(t,who,rid,body);
        WHEN 'option_list' THEN result := shop.option_list(t,who,rid,body);
        WHEN 'option_get' THEN result := shop.option_get(t,who,rid,body);
        WHEN 'credit_list' THEN result := shop.credit_list(t,who,rid,body);
        WHEN 'credit_issue' THEN result := shop.credit_issue(t,who,rid,body);
        WHEN 'session_update' THEN result := shop.session_update(t,who,rid,body);
        ELSE document := '404'; RETURN;
    END CASE;
    document := result::text;
EXCEPTION
    WHEN SQLSTATE 'BC400' OR invalid_text_representation OR numeric_value_out_of_range THEN document := '400'; RETURN;
    WHEN SQLSTATE 'BC403' THEN document := '403'; RETURN;
    WHEN SQLSTATE 'BC404' THEN document := '404'; RETURN;
    WHEN SQLSTATE 'BC409' OR unique_violation THEN document := '409'; RETURN;
    WHEN SQLSTATE 'BC412' THEN document := '412'; RETURN;
END $$;

-- Existing callers only need the response document or refusal marker.
CREATE FUNCTION shop.request(t text, who text, rid text, action text, payload text, sub_id text, privileged boolean)
RETURNS text LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT document FROM shop.request_result(t,who,rid,action,payload,sub_id,privileged)
$$;
