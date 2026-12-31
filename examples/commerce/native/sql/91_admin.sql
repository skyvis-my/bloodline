-- The router supplies the operation number. No request field is an SQL identifier.
-- Keep repeated filter values ordered, including indexed Medusa array spellings.
CREATE FUNCTION shop.admin_query(pairs jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
    WITH fields AS (
        SELECT regexp_replace(pair->>0, '\[[0-9]*\]$', '') AS name,
               pair->0 AS original, pair->1 AS value, pos
        FROM jsonb_array_elements(pairs) WITH ORDINALITY AS e(pair,pos)
    ), grouped AS (
        SELECT name, CASE WHEN count(*)=1 AND bool_and(original = to_jsonb(name))
                      THEN (jsonb_agg(value))->0 ELSE jsonb_agg(value ORDER BY pos) END AS value
        FROM fields GROUP BY name
    )
    SELECT coalesce(jsonb_object_agg(name,value),'{}'::jsonb) FROM grouped
$$;

-- A pending transfer is an order change, not an order edit. Staged order actions ask here first so
-- the required-version contract cannot flatten that refusal into a plain 400.
CREATE FUNCTION shop.edit_change_blocked(t text, rid text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN EXISTS (
        SELECT 1 FROM public."order" o
        JOIN public.order_change c ON c.order_id = o.id AND c.deleted_at IS NULL
        WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
          AND c.change_type = 'transfer' AND c.status = 'requested'
          AND NOT EXISTS (SELECT 1 FROM public.order_change e
              WHERE e.order_id = o.id AND e.change_type = 'bloodline_edit'
                AND e.deleted_at IS NULL AND e.status IN ('pending','requested'))
    ) THEN 'blocked' ELSE '' END
$$;

CREATE FUNCTION shop.admin_request(t text, who text, route integer, rid text, sub_id text,
    third_id text, payload text, pairs text, expected text, last_event text)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    filters jsonb := shop.admin_query(pairs::jsonb);
    body jsonb;
    result jsonb;
BEGIN
    IF payload <> '' THEN
        IF NOT critical.unique_fields(payload::json) THEN RETURN '400'; END IF;
        body := payload::jsonb;
        IF jsonb_typeof(body) <> 'object' AND NOT (route=161 AND jsonb_typeof(body)='array') THEN
            RETURN '400';
        END IF;
    ELSE
        body := '{}'::jsonb;
    END IF;
    PERFORM set_config('shop.query',filters::text,true),
            set_config('shop.has_body',(payload <> '')::text,true),
            set_config('shop.expected',expected,true),
            set_config('shop.last_event_id',last_event,true);
    -- Shipping eligibility spans options, zone coverage, location links, and regions.
    IF route IN (328, 329, 330, 343, 344, 345, 373, 374, 375, 378, 379, 380, 413, 414, 417, 418, 419, 420,
                 544, 545, 546, 802, 803, 804, 820) THEN
        PERFORM shop.lock_delivery_policy(t, true);
    END IF;
    CASE route
        -- catalog
        WHEN 421 THEN result := shop.api_get_products(t,who,rid,sub_id,third_id,filters);
        WHEN 422 THEN result := shop.api_get_products_one(t,who,rid,sub_id,third_id,filters);
        WHEN 146 THEN result := shop.api_variants_create(t,who,rid,sub_id,third_id,body);
        WHEN 149 THEN result := shop.api_taxonomy_createcategory(t,who,rid,sub_id,third_id,body);
        WHEN 152 THEN result := shop.api_taxonomy_createcollection(t,who,rid,sub_id,third_id,body);
        WHEN 155 THEN result := shop.api_taxonomy_createtag(t,who,rid,sub_id,third_id,body);
        WHEN 158 THEN result := shop.api_taxonomy_createtype(t,who,rid,sub_id,third_id,body);
        WHEN 159 THEN result := shop.api_locations_list(t,who,rid,sub_id,third_id,filters);
        WHEN 160 THEN result := shop.api_locations_get(t,who,rid,sub_id,third_id,filters);
        WHEN 161 THEN result := shop.api_locations_create(t,who,rid,sub_id,third_id,body);
        WHEN 162 THEN result := shop.api_channels_list(t,who,rid,sub_id,third_id,filters);
        WHEN 163 THEN result := shop.api_channels_get(t,who,rid,sub_id,third_id,filters);
        WHEN 164 THEN result := shop.api_channels_create(t,who,rid,sub_id,third_id,body);
        WHEN 1300 THEN result := shop.api_catalog_batch(t,who,rid,sub_id,third_id,body);
        WHEN 1302 THEN result := shop.api_catalog_delete(t,who,rid,sub_id,third_id,body);
        WHEN 1303 THEN result := shop.api_catalog_inventory_delete(t,who,rid,sub_id,third_id,body);
        WHEN 920 THEN result := shop.api_productgroups_collection_products(t,who,rid,sub_id,third_id,body);
        WHEN 921 THEN result := shop.api_productgroups_category_products(t,who,rid,sub_id,third_id,body);
        WHEN 1000 THEN result := shop.api_post_products_id_images_variants_batch(t,who,rid,sub_id,third_id,body);
        WHEN 1001 THEN result := shop.api_post_products_id_variants_images_batch(t,who,rid,sub_id,third_id,body);
        WHEN 802 THEN result := shop.api_fulfillmentcfg_location_providers(t,who,rid,sub_id,third_id,body);
        WHEN 803 THEN result := shop.api_fulfillmentcfg_location_sets(t,who,rid,sub_id,third_id,body);
        WHEN 804 THEN result := shop.api_fulfillmentcfg_location_channels(t,who,rid,sub_id,third_id,body);
        WHEN 940 THEN result := shop.api_variantlinks_draw(t,who,rid,sub_id,third_id,body);
        WHEN 941 THEN result := shop.api_variantlinks_settle(t,who,rid,sub_id,third_id,body);
        WHEN 942 THEN result := shop.api_variantlinks_drop(t,who,rid,sub_id,third_id,body);
        WHEN 943 THEN result := shop.api_variantlinks_batch(t,who,rid,sub_id,third_id,body);
        WHEN 900 THEN result := shop.api_levelbatch_post_inventory_items_id_location_levels_batch(t,who,rid,sub_id,third_id,body);
        WHEN 901 THEN result := shop.api_levelbatch_post_inventory_items_location_levels_batch(t,who,rid,sub_id,third_id,body);
        WHEN 902 THEN result := shop.api_levelbatch_post_reservations_id(t,who,rid,sub_id,third_id,body);
        WHEN 960 THEN result := shop.api_variantbatch_post_products_id_variants_batch(t,who,rid,sub_id,third_id,body);
        WHEN 982 THEN result := shop.api_option_change(t,who,rid,sub_id,third_id,body);
        WHEN 983 THEN result := shop.api_option_delete(t,who,rid,sub_id,third_id,body);
        WHEN 984 THEN result := shop.api_option_value_change(t,who,rid,sub_id,third_id,body);
        WHEN 985 THEN result := shop.api_option_value_delete(t,who,rid,sub_id,third_id,body);
        WHEN 980 THEN result := shop.api_optionbatch_create(t,who,rid,sub_id,third_id,body);
        WHEN 981 THEN result := shop.api_optionbatch_products_id_options_batch(t,who,rid,sub_id,third_id,body);
        WHEN 1020 THEN result := shop.api_dataexports_products(t,who,rid,sub_id,third_id,body);
        WHEN 1023 THEN result := shop.api_dataexports_inventory(t,who,rid,sub_id,third_id,body);
        WHEN 1040 THEN result := shop.api_productimport_stage(t,who,rid,sub_id,third_id,body);
        WHEN 1041 THEN result := shop.api_productimport_confirm(t,who,rid,sub_id,third_id,body);
        WHEN 1042 THEN result := shop.api_productimport_legacy_stage(t,who,rid,sub_id,third_id,body);
        WHEN 1043 THEN result := shop.api_productimport_legacy_confirm(t,who,rid,sub_id,third_id,body);
        WHEN 300 THEN result := shop.api_get_stock_levels(t,who,rid,sub_id,third_id,filters);
        WHEN 301 THEN result := shop.api_get_stock_levels_one(t,who,rid,sub_id,third_id,filters);
        WHEN 302 THEN result := shop.api_post_stock_levels(t,who,rid,sub_id,third_id,body);
        WHEN 303 THEN result := shop.api_get_reservations(t,who,rid,sub_id,third_id,filters);
        WHEN 304 THEN result := shop.api_get_reservations_one(t,who,rid,sub_id,third_id,filters);
        WHEN 305 THEN result := shop.api_post_reservations(t,who,rid,sub_id,third_id,body);
        WHEN 306 THEN result := shop.api_delete_reservations_one(t,who,rid,sub_id,third_id,body);
        WHEN 387 THEN result := shop.api_get_products_one_taxonomy(t,who,rid,sub_id,third_id,filters);
        WHEN 388 THEN result := shop.api_post_products_one_taxonomy(t,who,rid,sub_id,third_id,body);
        WHEN 389 THEN result := shop.api_get_sales_channels_one_products(t,who,rid,sub_id,third_id,filters);
        WHEN 390 THEN result := shop.api_post_sales_channels_one_products(t,who,rid,sub_id,third_id,body);
        WHEN 393 THEN result := shop.api_get_collections(t,who,rid,sub_id,third_id,filters);
        WHEN 394 THEN result := shop.api_get_collections_one(t,who,rid,sub_id,third_id,filters);
        WHEN 395 THEN result := shop.api_post_collections_one(t,who,rid,sub_id,third_id,body);
        WHEN 396 THEN result := shop.api_delete_collections_one(t,who,rid,sub_id,third_id,body);
        WHEN 397 THEN result := shop.api_get_product_categories(t,who,rid,sub_id,third_id,filters);
        WHEN 398 THEN result := shop.api_get_product_categories_one(t,who,rid,sub_id,third_id,filters);
        WHEN 399 THEN result := shop.api_post_product_categories_one(t,who,rid,sub_id,third_id,body);
        WHEN 400 THEN result := shop.api_delete_product_categories_one(t,who,rid,sub_id,third_id,body);
        WHEN 401 THEN result := shop.api_get_product_tags(t,who,rid,sub_id,third_id,filters);
        WHEN 402 THEN result := shop.api_get_product_tags_one(t,who,rid,sub_id,third_id,filters);
        WHEN 403 THEN result := shop.api_post_product_tags_one(t,who,rid,sub_id,third_id,body);
        WHEN 404 THEN result := shop.api_delete_product_tags_one(t,who,rid,sub_id,third_id,body);
        WHEN 405 THEN result := shop.api_get_product_types(t,who,rid,sub_id,third_id,filters);
        WHEN 406 THEN result := shop.api_get_product_types_one(t,who,rid,sub_id,third_id,filters);
        WHEN 407 THEN result := shop.api_post_product_types_one(t,who,rid,sub_id,third_id,body);
        WHEN 408 THEN result := shop.api_delete_product_types_one(t,who,rid,sub_id,third_id,body);
        WHEN 413 THEN result := shop.api_post_sales_channels_one(t,who,rid,sub_id,third_id,body);
        WHEN 414 THEN result := shop.api_delete_sales_channels_one(t,who,rid,sub_id,third_id,body);
        WHEN 419 THEN result := shop.api_post_stock_locations_one(t,who,rid,sub_id,third_id,body);
        WHEN 420 THEN result := shop.api_delete_stock_locations_one(t,who,rid,sub_id,third_id,body);
        WHEN 423 THEN result := shop.api_get_inventory_items(t,who,rid,sub_id,third_id,filters);
        WHEN 424 THEN result := shop.api_get_inventory_items_one(t,who,rid,sub_id,third_id,filters);
        WHEN 508 THEN result := shop.api_get_inventory_items_id_location_levels(t,who,rid,sub_id,third_id,filters);
        WHEN 513 THEN result := shop.api_get_products_id_variants(t,who,rid,sub_id,third_id,filters);
        WHEN 1199 THEN result := shop.api_get_variant_images(t,who,rid,sub_id,third_id,filters);
        WHEN 514 THEN result := shop.api_get_products_id_variants_variant(t,who,rid,sub_id,third_id,filters);
        WHEN 515 THEN result := shop.api_get_product_variants(t,who,rid,sub_id,third_id,filters);
        WHEN 516 THEN result := shop.api_get_product_options(t,who,rid,sub_id,third_id,filters);
        WHEN 517 THEN result := shop.api_get_product_options_id(t,who,rid,sub_id,third_id,filters);
        WHEN 518 THEN result := shop.api_get_product_options_id_values(t,who,rid,sub_id,third_id,filters);
        WHEN 519 THEN result := shop.api_get_product_options_id_values_value(t,who,rid,sub_id,third_id,filters);
        WHEN 520 THEN result := shop.api_get_products_id_options(t,who,rid,sub_id,third_id,filters);
        WHEN 526 THEN result := shop.api_post_inventory_items_id_location_levels(t,who,rid,sub_id,third_id,body);
        WHEN 527 THEN result := shop.api_post_inventory_items_id_location_levels_location(t,who,rid,sub_id,third_id,body);
        WHEN 528 THEN result := shop.api_delete_inventory_items_id_location_levels_location(t,who,rid,sub_id,third_id,body);
        WHEN 529 THEN result := shop.api_post_products_id_variants_variant(t,who,rid,sub_id,third_id,body);
        WHEN 530 THEN result := shop.api_delete_products_id_variants_variant(t,who,rid,sub_id,third_id,body);
        WHEN 537 THEN result := shop.api_post_inventory_items(t,who,rid,sub_id,third_id,body);
        WHEN 538 THEN result := shop.api_post_inventory_items_id(t,who,rid,sub_id,third_id,body);
        -- orders
        WHEN 143 THEN result := shop.api_reasons_create(t,who,rid,sub_id,third_id,body);
        WHEN 177 THEN result := shop.api_claims_list(t,who,rid,sub_id,third_id,filters);
        WHEN 178 THEN result := shop.api_claims_get(t,who,rid,sub_id,third_id,filters);
        WHEN 179 THEN result := shop.api_claims_create(t,who,rid,sub_id,third_id,body);
        WHEN 186 THEN result := shop.api_refunds_list(t,who,rid,sub_id,third_id,filters);
        WHEN 187 THEN result := shop.api_refunds_get(t,who,rid,sub_id,third_id,filters);
        WHEN 188 THEN result := shop.api_refunds_create(t,who,rid,sub_id,third_id,body);
        WHEN 1080 THEN result := shop.api_reasonedit_update(t,who,rid,sub_id,third_id,body);
        WHEN 1081 THEN result := shop.api_reasonedit_delete(t,who,rid,sub_id,third_id,body);
        WHEN 1220 THEN result := shop.api_payadmin_create(t,who,rid,sub_id,third_id,body);
        WHEN 1221 THEN result := shop.api_payadmin_session(t,who,rid,sub_id,third_id,body);
        WHEN 1222 THEN result := shop.api_payadmin_paid(t,who,rid,sub_id,third_id,body);
        WHEN 1225 THEN result := shop.api_payadmin_get(t,who,rid,sub_id,third_id,filters);
        WHEN 1223 THEN result := shop.api_payadmin_delete(t,who,rid,sub_id,third_id,body);
        WHEN 1224 THEN result := shop.api_payadmin_authorize(t,who,rid,sub_id,third_id,body);
        WHEN 1180 THEN result := shop.api_orderops_update(t,who,rid,sub_id,third_id,body);
        WHEN 1181 THEN result := shop.api_orderops_archive(t,who,rid,sub_id,third_id,body);
        WHEN 1182 THEN result := shop.api_orderops_complete(t,who,rid,sub_id,third_id,body);
        WHEN 1183 THEN result := shop.api_orderops_credit_line(t,who,rid,sub_id,third_id,body);
        WHEN 1022 THEN result := shop.api_dataexports_orders(t,who,rid,sub_id,third_id,body);
        WHEN 1200 THEN result := shop.api_orderowner_transfer(t,who,rid,sub_id,third_id,body);
        WHEN 1201 THEN result := shop.api_orderowner_transfer_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 1202 THEN result := shop.api_orderowner_transfer_guest(t,who,rid,sub_id,third_id,body);
        WHEN 1140 THEN result := shop.api_fulfilladmin_create(t,who,rid,sub_id,third_id,body);
        WHEN 1141 THEN result := shop.api_fulfilladmin_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 1142 THEN result := shop.api_fulfilladmin_shipment(t,who,rid,sub_id,third_id,body);
        WHEN 1143 THEN result := shop.api_fulfilladmin_order_create(t,who,rid,sub_id,third_id,body);
        WHEN 1144 THEN result := shop.api_fulfilladmin_order_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 1145 THEN result := shop.api_fulfilladmin_order_deliver(t,who,rid,sub_id,third_id,body);
        WHEN 1146 THEN result := shop.api_fulfilladmin_order_shipment(t,who,rid,sub_id,third_id,body);
        WHEN 331 THEN result := shop.api_get_refund_reasons(t,who,rid,sub_id,third_id,filters);
        WHEN 332 THEN result := shop.api_get_refund_reasons_one(t,who,rid,sub_id,third_id,filters);
        WHEN 333 THEN result := shop.api_post_refund_reasons(t,who,rid,sub_id,third_id,body);
        WHEN 334 THEN result := shop.api_post_refund_reasons_one(t,who,rid,sub_id,third_id,body);
        WHEN 335 THEN result := shop.api_delete_refund_reasons_one(t,who,rid,sub_id,third_id,body);
        WHEN 350 THEN result := shop.api_get_payments(t,who,rid,sub_id,third_id,filters);
        WHEN 580 THEN result := shop.api_return_begin(t,who,rid,sub_id,third_id,body);
        WHEN 581 THEN result := shop.api_return_update(t,who,rid,sub_id,third_id,body);
        WHEN 582 THEN result := shop.api_return_request(t,who,rid,sub_id,third_id,body);
        WHEN 583 THEN result := shop.api_return_withdraw(t,who,rid,sub_id,third_id,body);
        WHEN 584 THEN result := shop.api_return_receive(t,who,rid,sub_id,third_id,body);
        WHEN 585 THEN result := shop.api_return_undo(t,who,rid,sub_id,third_id,body);
        WHEN 586 THEN result := shop.api_return_confirm(t,who,rid,sub_id,third_id,body);
        WHEN 587 THEN result := shop.api_return_request_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 588 THEN result := shop.api_return_request_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 589 THEN result := shop.api_return_request_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 590 THEN result := shop.api_return_receive_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 591 THEN result := shop.api_return_receive_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 592 THEN result := shop.api_return_receive_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 593 THEN result := shop.api_return_dismiss_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 594 THEN result := shop.api_return_dismiss_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 595 THEN result := shop.api_return_dismiss_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 596 THEN result := shop.api_return_shipping_method_add(t,who,rid,sub_id,third_id,body);
        WHEN 598 THEN result := shop.api_return_shipping_method_edit(t,who,rid,sub_id,third_id,body);
        WHEN 597 THEN result := shop.api_return_shipping_method_remove(t,who,rid,sub_id,third_id,body);
        WHEN 353 THEN result := shop.api_get_returns(t,who,rid,sub_id,third_id,filters);
        WHEN 354 THEN result := shop.api_get_returns_one(t,who,rid,sub_id,third_id,filters);
        WHEN 355 THEN result := shop.api_post_returns_one_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 425 THEN result := shop.api_get_return_reasons(t,who,rid,sub_id,third_id,filters);
        WHEN 426 THEN result := shop.api_get_return_reasons_one(t,who,rid,sub_id,third_id,filters);
        WHEN 547 THEN result := shop.api_claim_request(t,who,rid,sub_id,third_id,body);
        WHEN 548 THEN result := shop.api_claim_withdraw(t,who,rid,sub_id,third_id,body);
        WHEN 549 THEN result := shop.api_claim_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 553 THEN result := shop.api_claim_claim_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 554 THEN result := shop.api_claim_claim_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 555 THEN result := shop.api_claim_claim_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 556 THEN result := shop.api_claim_inbound_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 557 THEN result := shop.api_claim_inbound_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 558 THEN result := shop.api_claim_inbound_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 559 THEN result := shop.api_claim_inbound_shipping_method_add(t,who,rid,sub_id,third_id,body);
        WHEN 560 THEN result := shop.api_claim_inbound_shipping_method_edit(t,who,rid,sub_id,third_id,body);
        WHEN 561 THEN result := shop.api_claim_inbound_shipping_method_remove(t,who,rid,sub_id,third_id,body);
        WHEN 562 THEN result := shop.api_claim_outbound_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 563 THEN result := shop.api_claim_outbound_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 564 THEN result := shop.api_claim_outbound_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 565 THEN result := shop.api_claim_outbound_shipping_method_add(t,who,rid,sub_id,third_id,body);
        WHEN 566 THEN result := shop.api_claim_outbound_shipping_method_edit(t,who,rid,sub_id,third_id,body);
        WHEN 567 THEN result := shop.api_claim_outbound_shipping_method_remove(t,who,rid,sub_id,third_id,body);
        WHEN 510 THEN result := shop.api_get_orders_id_changes(t,who,rid,sub_id,third_id,filters);
        WHEN 511 THEN result := shop.api_get_orders_id_line_items(t,who,rid,sub_id,third_id,filters);
        WHEN 534 THEN result := shop.api_get_orders_id_preview(t,who,rid,sub_id,third_id,filters);
        WHEN 535 THEN result := shop.api_get_orders_id_shipping_options(t,who,rid,sub_id,third_id,filters);
        WHEN 542 THEN result := shop.api_get_payments_payment_providers(t,who,rid,sub_id,third_id,filters);
        WHEN 543 THEN result := shop.api_post_orders_id_cancel(t,who,rid,sub_id,third_id,body);
        -- edits
        WHEN 165 THEN result := shop.api_groups_list(t,who,rid,sub_id,third_id,filters);
        WHEN 166 THEN result := shop.api_groups_get(t,who,rid,sub_id,third_id,filters);
        WHEN 167 THEN result := shop.api_groups_create(t,who,rid,sub_id,third_id,body);
        WHEN 180 THEN result := shop.api_exchanges_list(t,who,rid,sub_id,third_id,filters);
        WHEN 181 THEN result := shop.api_exchanges_get(t,who,rid,sub_id,third_id,filters);
        WHEN 182 THEN result := shop.api_exchanges_create(t,who,rid,sub_id,third_id,body);
        WHEN 183 THEN result := shop.api_drafts_list(t,who,rid,sub_id,third_id,filters);
        WHEN 184 THEN result := shop.api_drafts_get(t,who,rid,sub_id,third_id,filters);
        WHEN 185 THEN result := shop.api_drafts_create(t,who,rid,sub_id,third_id,body);
        WHEN 1260 THEN result := shop.api_customerremove_delete_customers_id(t,who,rid,sub_id,third_id,body);
        WHEN 1160 THEN result := shop.api_order_actions_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 1161 THEN result := shop.api_order_actions_items_one(t,who,rid,sub_id,third_id,body);
        WHEN 1162 THEN result := shop.api_order_actions_items_drop(t,who,rid,sub_id,third_id,body);
        WHEN 1163 THEN result := shop.api_order_actions_items_item(t,who,rid,sub_id,third_id,body);
        WHEN 1164 THEN result := shop.api_order_actions_ship_add(t,who,rid,sub_id,third_id,body);
        WHEN 1165 THEN result := shop.api_order_actions_ship_one(t,who,rid,sub_id,third_id,body);
        WHEN 1166 THEN result := shop.api_order_actions_ship_drop(t,who,rid,sub_id,third_id,body);
        WHEN 1167 THEN result := shop.api_order_actions_ship_method(t,who,rid,sub_id,third_id,body);
        WHEN 1168 THEN result := shop.api_order_actions_request(t,who,rid,sub_id,third_id,body);
        WHEN 1169 THEN result := shop.api_order_actions_apply(t,who,rid,sub_id,third_id,body);
        WHEN 1170 THEN result := shop.api_order_changes_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 1021 THEN result := shop.api_dataexports_customers(t,who,rid,sub_id,third_id,body);
        WHEN 336 THEN result := shop.api_get_notes(t,who,rid,sub_id,third_id,filters);
        WHEN 337 THEN result := shop.api_get_notes_one(t,who,rid,sub_id,third_id,filters);
        WHEN 338 THEN result := shop.api_post_notes(t,who,rid,sub_id,third_id,body);
        WHEN 339 THEN result := shop.api_post_notes_one(t,who,rid,sub_id,third_id,body);
        WHEN 340 THEN result := shop.api_delete_notes_one(t,who,rid,sub_id,third_id,body);
        WHEN 346 THEN result := shop.api_get_customers(t,who,rid,sub_id,third_id,filters);
        WHEN 347 THEN result := shop.api_get_customers_one(t,who,rid,sub_id,third_id,filters);
        WHEN 348 THEN result := shop.api_post_customers(t,who,rid,sub_id,third_id,body);
        WHEN 349 THEN result := shop.api_post_customers_one(t,who,rid,sub_id,third_id,body);
        WHEN 600 THEN result := shop.api_draft_update(t,who,rid,sub_id,third_id,body);
        WHEN 601 THEN result := shop.api_draft_delete(t,who,rid,sub_id,third_id,body);
        WHEN 602 THEN result := shop.api_draft_convert(t,who,rid,sub_id,third_id,body);
        WHEN 603 THEN result := shop.api_draft_begin(t,who,rid,sub_id,third_id,body);
        WHEN 604 THEN result := shop.api_draft_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 605 THEN result := shop.api_draft_request(t,who,rid,sub_id,third_id,body);
        WHEN 606 THEN result := shop.api_draft_confirm(t,who,rid,sub_id,third_id,body);
        WHEN 607 THEN result := shop.api_draft_add_item(t,who,rid,sub_id,third_id,body);
        WHEN 608 THEN result := shop.api_draft_edit_item(t,who,rid,sub_id,third_id,body);
        WHEN 609 THEN result := shop.api_draft_remove_item(t,who,rid,sub_id,third_id,body);
        WHEN 610 THEN result := shop.api_draft_set_item(t,who,rid,sub_id,third_id,body);
        WHEN 611 THEN result := shop.api_draft_add_promo(t,who,rid,sub_id,third_id,body);
        WHEN 612 THEN result := shop.api_draft_remove_promo(t,who,rid,sub_id,third_id,body);
        WHEN 613 THEN result := shop.api_draft_add_ship(t,who,rid,sub_id,third_id,body);
        WHEN 614 THEN result := shop.api_draft_edit_ship(t,who,rid,sub_id,third_id,body);
        WHEN 615 THEN result := shop.api_draft_remove_ship(t,who,rid,sub_id,third_id,body);
        WHEN 616 THEN result := shop.api_draft_set_ship(t,who,rid,sub_id,third_id,body);
        WHEN 617 THEN result := shop.api_draft_drop_ship(t,who,rid,sub_id,third_id,body);
        WHEN 366 THEN result := shop.api_get_order_edits(t,who,rid,sub_id,third_id,filters);
        WHEN 367 THEN result := shop.api_get_order_edits_one(t,who,rid,sub_id,third_id,filters);
        WHEN 368 THEN result := shop.api_post_order_edits(t,who,rid,sub_id,third_id,body);
        WHEN 369 THEN result := shop.api_delete_order_edits_one(t,who,rid,sub_id,third_id,body);
        WHEN 370 THEN result := shop.api_post_order_edits_one_confirm(t,who,rid,sub_id,third_id,body);
        WHEN 385 THEN result := shop.api_get_order_changes(t,who,rid,sub_id,third_id,filters);
        WHEN 386 THEN result := shop.api_get_order_changes_one(t,who,rid,sub_id,third_id,filters);
        WHEN 391 THEN result := shop.api_get_customer_groups_one_customers(t,who,rid,sub_id,third_id,filters);
        WHEN 392 THEN result := shop.api_post_customer_groups_one_customers(t,who,rid,sub_id,third_id,body);
        WHEN 415 THEN result := shop.api_post_customer_groups_one(t,who,rid,sub_id,third_id,body);
        WHEN 416 THEN result := shop.api_delete_customer_groups_one(t,who,rid,sub_id,third_id,body);
        WHEN 550 THEN result := shop.api_exchange_request(t,who,rid,sub_id,third_id,body);
        WHEN 551 THEN result := shop.api_exchange_withdraw(t,who,rid,sub_id,third_id,body);
        WHEN 552 THEN result := shop.api_exchange_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 568 THEN result := shop.api_exchange_inbound_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 569 THEN result := shop.api_exchange_inbound_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 570 THEN result := shop.api_exchange_inbound_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 571 THEN result := shop.api_exchange_inbound_shipping_method_add(t,who,rid,sub_id,third_id,body);
        WHEN 572 THEN result := shop.api_exchange_inbound_shipping_method_edit(t,who,rid,sub_id,third_id,body);
        WHEN 573 THEN result := shop.api_exchange_inbound_shipping_method_remove(t,who,rid,sub_id,third_id,body);
        WHEN 574 THEN result := shop.api_exchange_outbound_items_add(t,who,rid,sub_id,third_id,body);
        WHEN 575 THEN result := shop.api_exchange_outbound_items_edit(t,who,rid,sub_id,third_id,body);
        WHEN 576 THEN result := shop.api_exchange_outbound_items_remove(t,who,rid,sub_id,third_id,body);
        WHEN 577 THEN result := shop.api_exchange_outbound_shipping_method_add(t,who,rid,sub_id,third_id,body);
        WHEN 578 THEN result := shop.api_exchange_outbound_shipping_method_edit(t,who,rid,sub_id,third_id,body);
        WHEN 579 THEN result := shop.api_exchange_outbound_shipping_method_remove(t,who,rid,sub_id,third_id,body);
        WHEN 502 THEN result := shop.api_get_customers_id_addresses(t,who,rid,sub_id,third_id,filters);
        WHEN 503 THEN result := shop.api_get_customers_id_addresses_address(t,who,rid,sub_id,third_id,filters);
        WHEN 522 THEN result := shop.api_post_customers_id_addresses(t,who,rid,sub_id,third_id,body);
        WHEN 523 THEN result := shop.api_post_customers_id_addresses_address(t,who,rid,sub_id,third_id,body);
        WHEN 524 THEN result := shop.api_delete_customers_id_addresses_address(t,who,rid,sub_id,third_id,body);
        WHEN 525 THEN result := shop.api_post_customers_id_customer_groups(t,who,rid,sub_id,third_id,body);
        -- pricing
        WHEN 144 THEN result := shop.api_locales_create(t,who,rid,sub_id,third_id,body);
        WHEN 168 THEN result := shop.api_pricelists_list(t,who,rid,sub_id,third_id,filters);
        WHEN 169 THEN result := shop.api_pricelists_get(t,who,rid,sub_id,third_id,filters);
        WHEN 170 THEN result := shop.api_pricelists_create(t,who,rid,sub_id,third_id,body);
        WHEN 174 THEN result := shop.api_campaigns_list(t,who,rid,sub_id,third_id,filters);
        WHEN 175 THEN result := shop.api_campaigns_get(t,who,rid,sub_id,third_id,filters);
        WHEN 176 THEN result := shop.api_campaigns_create(t,who,rid,sub_id,third_id,body);
        WHEN 189 THEN result := shop.api_pricerules_list(t,who,rid,sub_id,third_id,filters);
        WHEN 190 THEN result := shop.api_pricerules_get(t,who,rid,sub_id,third_id,filters);
        WHEN 191 THEN result := shop.api_pricerules_create(t,who,rid,sub_id,third_id,body);
        WHEN 195 THEN result := shop.api_zones_list(t,who,rid,sub_id,third_id,filters);
        WHEN 196 THEN result := shop.api_zones_get(t,who,rid,sub_id,third_id,filters);
        WHEN 197 THEN result := shop.api_zones_create(t,who,rid,sub_id,third_id,body);
        WHEN 840 THEN result := shop.api_taxrules_post_tax_rates_id_rules(t,who,rid,sub_id,third_id,body);
        WHEN 841 THEN result := shop.api_taxrules_delete_tax_rates_id_rules_child(t,who,rid,sub_id,third_id,body);
        WHEN 842 THEN result := shop.api_taxrules_delete_tax_regions_id(t,who,rid,sub_id,third_id,body);
        WHEN 783 THEN result := shop.api_featureinfo_tax_providers(t,who,rid,sub_id,third_id,filters);
        WHEN 860 THEN result := shop.api_pricebatch_update(t,who,rid,sub_id,third_id,body);
        WHEN 861 THEN result := shop.api_pricebatch_delete(t,who,rid,sub_id,third_id,body);
        WHEN 862 THEN result := shop.api_pricebatch_prices_batch(t,who,rid,sub_id,third_id,body);
        WHEN 863 THEN result := shop.api_pricebatch_products(t,who,rid,sub_id,third_id,body);
        WHEN 760 THEN result := shop.api_localecfg_settings(t,who,rid,sub_id,third_id,filters);
        WHEN 761 THEN result := shop.api_localecfg_entities(t,who,rid,sub_id,third_id,filters);
        WHEN 762 THEN result := shop.api_localecfg_statistics(t,who,rid,sub_id,third_id,filters);
        WHEN 763 THEN result := shop.api_localecfg_settings_batch(t,who,rid,sub_id,third_id,body);
        WHEN 880 THEN result := shop.api_promorules_list_rules(t,who,rid,sub_id,third_id,filters);
        WHEN 881 THEN result := shop.api_promorules_attribute_options(t,who,rid,sub_id,third_id,filters);
        WHEN 882 THEN result := shop.api_promorules_value_options(t,who,rid,sub_id,third_id,filters);
        WHEN 883 THEN result := shop.api_promorules_rules_batch(t,who,rid,sub_id,third_id,body);
        WHEN 884 THEN result := shop.api_promorules_target_rules_batch(t,who,rid,sub_id,third_id,body);
        WHEN 885 THEN result := shop.api_promorules_buy_rules_batch(t,who,rid,sub_id,third_id,body);
        WHEN 740 THEN result := shop.api_labelsadmin_get_property_labels(t,who,rid,sub_id,third_id,filters);
        WHEN 741 THEN result := shop.api_labelsadmin_get_property_labels_id(t,who,rid,sub_id,third_id,filters);
        WHEN 742 THEN result := shop.api_labelsadmin_post_property_labels(t,who,rid,sub_id,third_id,body);
        WHEN 743 THEN result := shop.api_labelsadmin_post_property_labels_id(t,who,rid,sub_id,third_id,body);
        WHEN 744 THEN result := shop.api_labelsadmin_post_property_labels_batch(t,who,rid,sub_id,third_id,body);
        WHEN 745 THEN result := shop.api_labelsadmin_delete_property_labels_id(t,who,rid,sub_id,third_id,body);
        WHEN 317 THEN result := shop.api_get_stores(t,who,rid,sub_id,third_id,filters);
        WHEN 318 THEN result := shop.api_get_stores_one(t,who,rid,sub_id,third_id,filters);
        WHEN 319 THEN result := shop.api_post_stores(t,who,rid,sub_id,third_id,body);
        WHEN 320 THEN result := shop.api_post_stores_one(t,who,rid,sub_id,third_id,body);
        WHEN 321 THEN result := shop.api_get_tax_rates(t,who,rid,sub_id,third_id,filters);
        WHEN 322 THEN result := shop.api_get_tax_rates_one(t,who,rid,sub_id,third_id,filters);
        WHEN 323 THEN result := shop.api_post_tax_rates(t,who,rid,sub_id,third_id,body);
        WHEN 324 THEN result := shop.api_post_tax_rates_one(t,who,rid,sub_id,third_id,body);
        WHEN 325 THEN result := shop.api_delete_tax_rates_one(t,who,rid,sub_id,third_id,body);
        WHEN 356 THEN result := shop.api_get_translations(t,who,rid,sub_id,third_id,filters);
        WHEN 357 THEN result := shop.api_get_translations_one(t,who,rid,sub_id,third_id,filters);
        WHEN 358 THEN result := shop.api_post_translations(t,who,rid,sub_id,third_id,body);
        WHEN 359 THEN result := shop.api_post_translations_one(t,who,rid,sub_id,third_id,body);
        WHEN 360 THEN result := shop.api_delete_translations_one(t,who,rid,sub_id,third_id,body);
        WHEN 361 THEN result := shop.api_get_price_preferences(t,who,rid,sub_id,third_id,filters);
        WHEN 362 THEN result := shop.api_get_price_preferences_one(t,who,rid,sub_id,third_id,filters);
        WHEN 363 THEN result := shop.api_post_price_preferences(t,who,rid,sub_id,third_id,body);
        WHEN 364 THEN result := shop.api_post_price_preferences_one(t,who,rid,sub_id,third_id,body);
        WHEN 365 THEN result := shop.api_delete_price_preferences_one(t,who,rid,sub_id,third_id,body);
        WHEN 371 THEN result := shop.api_get_regions(t,who,rid,sub_id,third_id,filters);
        WHEN 372 THEN result := shop.api_get_regions_one(t,who,rid,sub_id,third_id,filters);
        WHEN 373 THEN result := shop.api_post_regions(t,who,rid,sub_id,third_id,body);
        WHEN 374 THEN result := shop.api_post_regions_one(t,who,rid,sub_id,third_id,body);
        WHEN 375 THEN result := shop.api_delete_regions_one(t,who,rid,sub_id,third_id,body);
        WHEN 409 THEN result := shop.api_post_promotions_one(t,who,rid,sub_id,third_id,body);
        WHEN 410 THEN result := shop.api_delete_promotions_one(t,who,rid,sub_id,third_id,body);
        WHEN 411 THEN result := shop.api_post_campaigns_one(t,who,rid,sub_id,third_id,body);
        WHEN 412 THEN result := shop.api_delete_campaigns_one(t,who,rid,sub_id,third_id,body);
        WHEN 427 THEN result := shop.api_get_locales(t,who,rid,sub_id,third_id,filters);
        WHEN 504 THEN result := shop.api_get_currencies(t,who,rid,sub_id,third_id,filters);
        WHEN 505 THEN result := shop.api_get_currencies_id(t,who,rid,sub_id,third_id,filters);
        WHEN 509 THEN result := shop.api_get_locales_id(t,who,rid,sub_id,third_id,filters);
        WHEN 512 THEN result := shop.api_get_price_lists_id_prices(t,who,rid,sub_id,third_id,filters);
        WHEN 531 THEN result := shop.api_post_tax_regions_id(t,who,rid,sub_id,third_id,body);
        WHEN 532 THEN result := shop.api_post_translations_batch(t,who,rid,sub_id,third_id,body);
        WHEN 533 THEN result := shop.api_post_campaigns_id_promotions(t,who,rid,sub_id,third_id,body);
        -- shipping
        WHEN 192 THEN result := shop.api_profiles_list(t,who,rid,sub_id,third_id,filters);
        WHEN 193 THEN result := shop.api_profiles_get(t,who,rid,sub_id,third_id,filters);
        WHEN 194 THEN result := shop.api_profiles_create(t,who,rid,sub_id,third_id,body);
        WHEN 720 THEN result := shop.api_layoutconfig_configurations(t,who,rid,sub_id,third_id,filters);
        WHEN 721 THEN result := shop.api_layoutconfig_id_configuration(t,who,rid,sub_id,third_id,filters);
        WHEN 722 THEN result := shop.api_layoutconfig_id_configuration_set(t,who,rid,sub_id,third_id,body);
        WHEN 723 THEN result := shop.api_layoutconfig_id_configuration_clear(t,who,rid,sub_id,third_id,body);
        WHEN 800 THEN result := shop.api_fulfillmentcfg_providers(t,who,rid,sub_id,third_id,filters);
        WHEN 801 THEN result := shop.api_fulfillmentcfg_provider_options(t,who,rid,sub_id,third_id,filters);
        WHEN 700 THEN result := shop.api_viewconfig_entities(t,who,rid,sub_id,third_id,filters);
        WHEN 701 THEN result := shop.api_viewconfig_columns(t,who,rid,sub_id,third_id,filters);
        WHEN 702 THEN result := shop.api_viewconfig_list(t,who,rid,sub_id,third_id,filters);
        WHEN 703 THEN result := shop.api_viewconfig_create(t,who,rid,sub_id,third_id,body);
        WHEN 704 THEN result := shop.api_viewconfig_get(t,who,rid,sub_id,third_id,filters);
        WHEN 705 THEN result := shop.api_viewconfig_update(t,who,rid,sub_id,third_id,body);
        WHEN 706 THEN result := shop.api_viewconfig_delete(t,who,rid,sub_id,third_id,body);
        WHEN 707 THEN result := shop.api_viewconfig_active_get(t,who,rid,sub_id,third_id,filters);
        WHEN 708 THEN result := shop.api_viewconfig_active_set(t,who,rid,sub_id,third_id,body);
        WHEN 1280 THEN result := shop.api_keyadmin_list(t,who,rid,sub_id,third_id,filters);
        WHEN 1281 THEN result := shop.api_keyadmin_create(t,who,rid,sub_id,third_id,body);
        WHEN 1282 THEN result := shop.api_keyadmin_get(t,who,rid,sub_id,third_id,filters);
        WHEN 1283 THEN result := shop.api_keyadmin_update(t,who,rid,sub_id,third_id,body);
        WHEN 1284 THEN result := shop.api_keyadmin_revoke(t,who,rid,sub_id,third_id,body);
        WHEN 1285 THEN result := shop.api_keyadmin_channels(t,who,rid,sub_id,third_id,body);
        WHEN 1286 THEN result := shop.api_keyadmin_delete(t,who,rid,sub_id,third_id,body);
        WHEN 1249 THEN result := shop.api_staff_reset(t,who,rid,sub_id,third_id,body);
        WHEN 1240 THEN result := shop.api_staffroles_me(t,who,rid,sub_id,third_id,filters);
        WHEN 1241 THEN result := shop.api_staffroles_me_revise(t,who,rid,sub_id,third_id,body);
        WHEN 1242 THEN result := shop.api_staffroles_roles(t,who,rid,sub_id,third_id,filters);
        WHEN 1243 THEN result := shop.api_staffroles_roles_grant(t,who,rid,sub_id,third_id,body);
        WHEN 1244 THEN result := shop.api_staffroles_roles_drop(t,who,rid,sub_id,third_id,body);
        WHEN 1245 THEN result := shop.api_staffroles_role_drop(t,who,rid,sub_id,third_id,body);
        WHEN 1246 THEN result := shop.api_staffroles_providers(t,who,rid,sub_id,third_id,filters);
        WHEN 1247 THEN result := shop.api_staffroles_providers_link(t,who,rid,sub_id,third_id,body);
        WHEN 820 THEN result := shop.api_shippingrules_batch(t,who,rid,sub_id,third_id,body);
        WHEN 307 THEN result := shop.api_get_users(t,who,rid,sub_id,third_id,filters);
        WHEN 308 THEN result := shop.api_get_users_one(t,who,rid,sub_id,third_id,filters);
        WHEN 309 THEN result := shop.api_post_users(t,who,rid,sub_id,third_id,body);
        WHEN 310 THEN result := shop.api_post_users_one(t,who,rid,sub_id,third_id,body);
        WHEN 311 THEN result := shop.api_delete_users_one(t,who,rid,sub_id,third_id,body);
        WHEN 312 THEN result := shop.api_get_invites(t,who,rid,sub_id,third_id,filters);
        WHEN 313 THEN result := shop.api_get_invites_one(t,who,rid,sub_id,third_id,filters);
        WHEN 621 THEN result := shop.api_file_upload(t,who,rid,sub_id,third_id,body);
        WHEN 620 THEN result := shop.api_upload_grant(t,who,rid,sub_id,third_id,body);
        WHEN 619 THEN result := shop.api_invite_accept(t,who,rid,sub_id,third_id,body);
        WHEN 314 THEN result := shop.api_post_invites(t,who,rid,sub_id,third_id,body);
        WHEN 315 THEN result := shop.api_delete_invites_one(t,who,rid,sub_id,third_id,body);
        WHEN 316 THEN result := shop.api_post_invites_one_resend(t,who,rid,sub_id,third_id,body);
        WHEN 326 THEN result := shop.api_get_shipping_option_types(t,who,rid,sub_id,third_id,filters);
        WHEN 327 THEN result := shop.api_get_shipping_option_types_one(t,who,rid,sub_id,third_id,filters);
        WHEN 328 THEN result := shop.api_post_shipping_option_types(t,who,rid,sub_id,third_id,body);
        WHEN 329 THEN result := shop.api_post_shipping_option_types_one(t,who,rid,sub_id,third_id,body);
        WHEN 330 THEN result := shop.api_delete_shipping_option_types_one(t,who,rid,sub_id,third_id,body);
        WHEN 341 THEN result := shop.api_get_fulfillment_sets(t,who,rid,sub_id,third_id,filters);
        WHEN 342 THEN result := shop.api_get_fulfillment_sets_one(t,who,rid,sub_id,third_id,filters);
        WHEN 343 THEN result := shop.api_post_fulfillment_sets(t,who,rid,sub_id,third_id,body);
        WHEN 344 THEN result := shop.api_post_fulfillment_sets_one(t,who,rid,sub_id,third_id,body);
        WHEN 345 THEN result := shop.api_delete_fulfillment_sets_one(t,who,rid,sub_id,third_id,body);
        WHEN 376 THEN result := shop.api_get_shipping_options(t,who,rid,sub_id,third_id,filters);
        WHEN 377 THEN result := shop.api_get_shipping_options_one(t,who,rid,sub_id,third_id,filters);
        WHEN 378 THEN result := shop.api_post_shipping_options(t,who,rid,sub_id,third_id,body);
        WHEN 379 THEN result := shop.api_post_shipping_options_one(t,who,rid,sub_id,third_id,body);
        WHEN 380 THEN result := shop.api_delete_shipping_options_one(t,who,rid,sub_id,third_id,body);
        WHEN 381 THEN result := shop.api_get_uploads(t,who,rid,sub_id,third_id,filters);
        WHEN 382 THEN result := shop.api_get_uploads_one(t,who,rid,sub_id,third_id,filters);
        WHEN 383 THEN result := shop.api_post_uploads(t,who,rid,sub_id,third_id,body);
        WHEN 384 THEN result := shop.api_delete_uploads_one(t,who,rid,sub_id,third_id,body);
        WHEN 417 THEN result := shop.api_post_shipping_profiles_one(t,who,rid,sub_id,third_id,body);
        WHEN 418 THEN result := shop.api_delete_shipping_profiles_one(t,who,rid,sub_id,third_id,body);
        WHEN 544 THEN result := shop.api_zone_add(t,who,rid,sub_id,third_id,body);
        WHEN 545 THEN result := shop.api_zone_edit(t,who,rid,sub_id,third_id,body);
        WHEN 546 THEN result := shop.api_zone_drop(t,who,rid,sub_id,third_id,body);
        WHEN 536 THEN result := shop.api_get_fulfillment_sets_id_service_zones_zone(t,who,rid,sub_id,third_id,filters);
        -- ops
        WHEN 171 THEN result := shop.api_notifications_list(t,who,rid,sub_id,third_id,filters);
        WHEN 172 THEN result := shop.api_notifications_get(t,who,rid,sub_id,third_id,filters);
        WHEN 173 THEN result := shop.api_notifications_create(t,who,rid,sub_id,third_id,body);
        WHEN 780 THEN result := shop.api_featureinfo_modules(t,who,rid,sub_id,third_id,filters);
        WHEN 781 THEN result := shop.api_featureinfo_plugins(t,who,rid,sub_id,third_id,filters);
        WHEN 782 THEN result := shop.api_featureinfo_flags(t,who,rid,sub_id,third_id,filters);
        WHEN 1100 THEN result := shop.api_eventadmin_delivered_list(t,who,rid,sub_id,third_id,filters);
        WHEN 1101 THEN result := shop.api_eventadmin_delivered_get(t,who,rid,sub_id,third_id,filters);
        WHEN 1102 THEN result := shop.api_eventadmin_delivered_payload(t,who,rid,sub_id,third_id,filters);
        WHEN 1103 THEN result := shop.api_eventadmin_failed_list(t,who,rid,sub_id,third_id,filters);
        WHEN 1104 THEN result := shop.api_eventadmin_failed_get(t,who,rid,sub_id,third_id,filters);
        WHEN 1105 THEN result := shop.api_eventadmin_failed_payload(t,who,rid,sub_id,third_id,filters);
        WHEN 1106 THEN result := shop.api_eventadmin_subscribers(t,who,rid,sub_id,third_id,filters);
        WHEN 1107 THEN result := shop.api_eventadmin_failed_discard(t,who,rid,sub_id,third_id,body);
        WHEN 1108 THEN result := shop.api_eventadmin_failed_retry(t,who,rid,sub_id,third_id,body);
        WHEN 1109 THEN result := shop.api_eventadmin_failed_retry_preview(t,who,rid,sub_id,third_id,body);
        WHEN 1060 THEN result := shop.api_indexjobs_reindex(t,who,rid,sub_id,third_id,body);
        WHEN 1061 THEN result := shop.api_indexjobs_delete(t,who,rid,sub_id,third_id,body);
        WHEN 1062 THEN result := shop.api_indexjobs_sync(t,who,rid,sub_id,third_id,body);
        WHEN 1120 THEN result := shop.api_wf_list(t,who,rid,sub_id,third_id,filters);
        WHEN 1121 THEN result := shop.api_wf_get(t,who,rid,sub_id,third_id,filters);
        WHEN 1122 THEN result := shop.api_wf_pair(t,who,rid,sub_id,third_id,filters);
        WHEN 1123 THEN result := shop.api_wf_feed(t,who,rid,sub_id,third_id,filters);
        WHEN 1124 THEN result := shop.api_wf_pair_feed(t,who,rid,sub_id,third_id,filters);
        WHEN 1125 THEN result := shop.api_wf_run(t,who,rid,sub_id,third_id,body);
        WHEN 1126 THEN result := shop.api_wf_cancel(t,who,rid,sub_id,third_id,body);
        WHEN 1127 THEN result := shop.api_wf_retry(t,who,rid,sub_id,third_id,body);
        WHEN 1128 THEN result := shop.api_wf_failure(t,who,rid,sub_id,third_id,body);
        WHEN 1129 THEN result := shop.api_wf_success(t,who,rid,sub_id,third_id,body);
        WHEN 500 THEN result := shop.api_get_audit_logs(t,who,rid,sub_id,third_id,filters);
        WHEN 501 THEN result := shop.api_get_audit_logs_id(t,who,rid,sub_id,third_id,filters);
        WHEN 506 THEN result := shop.api_get_events_queue(t,who,rid,sub_id,third_id,filters);
        WHEN 507 THEN result := shop.api_get_events_summary(t,who,rid,sub_id,third_id,filters);
        WHEN 521 THEN result := shop.api_get_search(t,who,rid,sub_id,third_id,filters);
        WHEN 540 THEN result := shop.api_get_search_indexes(t,who,rid,sub_id,third_id,filters);
        WHEN 541 THEN result := shop.api_get_index_details(t,who,rid,sub_id,third_id,filters);
        ELSE RETURN '404';
    END CASE;
    IF result IS NULL THEN RAISE EXCEPTION 'Missing response from admin route %', route; END IF;
    IF route IN (1123,1124) AND jsonb_typeof(result)='string' THEN RETURN result #>> '{}'; END IF;
    RETURN result::text;
EXCEPTION
    WHEN SQLSTATE 'BC453' THEN RETURN 'promo-used';
    WHEN SQLSTATE 'BC447' THEN RETURN 'promo-strategy';
    WHEN SQLSTATE 'BC448' THEN RETURN 'promo-buy-quantity';
    WHEN SQLSTATE 'BC449' THEN RETURN 'promo-auto-limit';
    WHEN SQLSTATE 'BC450' THEN RETURN 'promo-standard-buy';
    WHEN SQLSTATE 'BC451' THEN RETURN 'promo-missing-rule:' || SQLERRM;
    WHEN SQLSTATE 'BC438' THEN RETURN CASE WHEN route IN (1040,1042) THEN 'import-error:' || SQLERRM ELSE '400' END;
    WHEN SQLSTATE 'BC436' THEN RETURN CASE WHEN route = 1202 THEN 'same-guest:' || SQLERRM ELSE '400' END;
    WHEN SQLSTATE 'BC437' THEN RETURN CASE WHEN route = 1202 THEN 'registered-guest:' || SQLERRM ELSE '400' END;
    WHEN SQLSTATE 'BC433' THEN RETURN CASE WHEN route = 1200 THEN 'guest-account:' || SQLERRM ELSE '400' END;
    WHEN SQLSTATE 'BC432' THEN RETURN CASE WHEN route = 1303 THEN 'item-reserved' ELSE '409' END;
    WHEN SQLSTATE 'BC431' THEN RETURN CASE WHEN route IN (305,902) THEN 'shortage:' || SQLERRM ELSE '409' END;
    WHEN SQLSTATE 'BC430' THEN RETURN CASE WHEN route = 527 THEN 'level-invalid:' || SQLERRM ELSE '400' END;
    WHEN SQLSTATE 'BC429' THEN RETURN CASE WHEN route = 526 THEN 'location-missing:' || SQLERRM ELSE '404' END;
    WHEN SQLSTATE 'BC428' THEN
        IF route = 528 THEN RETURN 'level-reserved'; END IF;
        RETURN '409';
    WHEN SQLSTATE 'BC426' THEN RETURN CASE WHEN route IN (980,981,982) THEN 'option-invalid:' || SQLERRM ELSE '400' END;
    WHEN SQLSTATE 'BC427' THEN RETURN CASE WHEN route = 982 THEN 'option-missing:' || SQLERRM ELSE '404' END;
    WHEN SQLSTATE 'BC425' THEN RETURN 'stocked:' || SQLERRM;
    WHEN SQLSTATE 'BC460' THEN
        RETURN CASE WHEN route IN (378,379,820) THEN 'option-field:' || SQLERRM
            WHEN route = 1180 AND SQLERRM = 'Country code cannot be changed' THEN 'order-country:' || SQLERRM
            WHEN route = 1180 AND SQLERRM = 'The email is not valid' THEN 'order-email:' || SQLERRM
            WHEN route = 543 AND SQLERRM = 'Cannot cancel a completed order. Please use the return process to handle refunds or exchanges.' THEN 'order-cancel-completed:' || SQLERRM
            ELSE '400' END;
    WHEN SQLSTATE 'BC461' THEN
        RETURN CASE WHEN route = 820 THEN 'option-relation:' || SQLERRM ELSE '404' END;
    WHEN SQLSTATE 'BC400' OR invalid_text_representation OR numeric_value_out_of_range
        OR check_violation OR not_null_violation THEN RETURN '400';
    WHEN SQLSTATE 'BC401' OR SQLSTATE 'BC403' THEN RETURN '403';
    WHEN SQLSTATE 'BC404' THEN
        IF route = 527 THEN RETURN 'level-missing'; END IF;
        RETURN '404';
    WHEN SQLSTATE 'BC409' OR unique_violation OR foreign_key_violation THEN RETURN '409';
    WHEN SQLSTATE 'BC412' THEN RETURN '412';
END $$;
