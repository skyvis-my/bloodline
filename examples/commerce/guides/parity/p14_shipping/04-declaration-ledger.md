# p14 Declaration Ledger - Fulfillment sets, providers, stock locations, shipping options and profiles

73 active upstream declarations across 11 Medusa 2.25.6 integration specs. 2 skipped (C20, C22) are excluded.

## Cluster A - Fulfillment sets and service zones (7 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| fulfillment-sets.spec.ts:43 | A1: delete a fulfillment set | DELETE /admin/fulfillment-sets/:id | COVERED | native/admin/shipping/18_sets.sql:475 `shop.api_delete_fulfillment_sets_one`; tested in sets.blood:3 and p14_read_checks.blood:16 | -- |
| fulfillment-sets.spec.ts:58 | A2: create/update/delete service zone | POST+POST+DELETE+GET /admin/fulfillment-sets/:id/service-zones | COVERED | native/admin/shipping/18_sets.sql:425,430,453 `shop.api_zone_add/edit/drop`; tested in sets.blood:3 and p14_read_checks.blood:32 | -- |
| fulfillment-sets.spec.ts:237 | A3: invalid geo-zone type rejected | POST /admin/fulfillment-sets/:id/service-zones | COVERED | native/admin/shipping/18_sets.sql `shop.shipping_zone_cover` validates type discriminator; tested in p14_read_checks.blood:77 and p14_sql_validate.sql `shop.p14_geo_zone_type_valid` | -- |
| fulfillment-sets.spec.ts:301 | A4: 404 when fulfillment set missing | DELETE /admin/fulfillment-sets/foo/service-zones/bar | COVERED | native/admin/shipping/18_sets.sql `shop.shipping_zone_parent` raises 404; tested in p14_read_checks.blood (p14_a4_unknown_set_delete) | -- |
| fulfillment-sets.spec.ts:315 | A5: 404 when service zone missing | DELETE /admin/fulfillment-sets/:id/service-zones/foo | COVERED | native/admin/shipping/18_sets.sql:453 `shop.api_zone_drop` validates zone existence; tested in p14_read_checks.blood (p14_a5_unknown_zone_on_set) | -- |
| fulfillment-sets-rbac.spec.ts:87 | A6: 403 without fulfillment_set:update | POST /admin/fulfillment-sets/:id/service-zones | MISSING | No RBAC module exists; all admin users have equal access via single admin flag | Implement fine-grained RBAC for fulfillment_set:update permission; patch into `shop.shipping_zone_write` per PATCHES.md |
| fulfillment-sets-rbac.spec.ts:99 | A7: 200 with fulfillment_set:update | POST /admin/fulfillment-sets/:id/service-zones | MISSING | Same as A6 - no RBAC module | Same as A6 |

## Cluster B - Fulfillment providers and stock locations (22 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| fulfillment-provider.spec.ts:29 | B1: list all fulfillment providers | GET /admin/fulfillment-providers | COVERED | native/admin/shipping/11_layouts.sql:212 `shop.api_fulfillmentcfg_providers`; tested in layouts.blood:66 `shipping_layout_providers()` | -- |
| fulfillment-provider.spec.ts:50 | B2: list providers scoped by stock_location_id | GET /admin/fulfillment-providers?stock_location_id=... | COVERED | native/admin/shipping/11_layouts.sql:212 `shop.api_fulfillmentcfg_providers` accepts stock_location_id filter; tested in layouts.blood:66 | -- |
| stock-location.spec.ts:73 | B3: create stock location with address | POST /admin/stock-locations | COVERED | native/admin/catalog/locations.sql:228 `shop.api_locations_create`; tested in catalog/locations.blood:3 | -- |
| stock-location.spec.ts:98 | B4: create with address metadata | POST /admin/stock-locations | COVERED | native/admin/catalog/locations.sql:228 `shop.api_locations_create` preserves metadata; tested in locations.blood:3 | -- |
| stock-location.spec.ts:131 | B5: create and retrieve with metadata | POST+GET /admin/stock-locations | COVERED | native/admin/catalog/locations.sql:228,73 `shop.api_locations_create`+`shop.api_locations_get`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:174 | B6: list stock locations | GET /admin/stock-locations | COVERED | native/admin/catalog/locations.sql:93 `shop.api_locations_list`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:187 | B7: filter by name | GET /admin/stock-locations?name=... | COVERED | native/admin/catalog/locations.sql:93 `shop.api_locations_list` with name filter; tested in locations.blood:3 | -- |
| stock-location.spec.ts:199 | B8: filter by q partial name | GET /admin/stock-locations?q=... | COVERED | native/admin/catalog/locations.sql:93 `shop.api_locations_list` with q filter; tested in locations.blood:3 | -- |
| stock-location.spec.ts:211 | B9: filter by sales_channel_id | GET /admin/stock-locations?sales_channel_id=... | COVERED | native/admin/catalog/locations.sql:93 `shop.api_locations_list` with sales_channel_id; tested in locations.blood:3 | -- |
| stock-location.spec.ts:233 | B10: update stock location name | POST /admin/stock-locations/:id | COVERED | native/admin/catalog/locations.sql `shop.api_post_stock_locations_one`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:245 | B11: update address preserves id | POST /admin/stock-locations/:id (twice) | COVERED | native/admin/catalog/locations.sql `shop.api_post_stock_locations_one` reuses address row; tested in locations.blood:3 | -- |
| stock-location.spec.ts:297 | B12: update address metadata | POST /admin/stock-locations/:id | COVERED | native/admin/catalog/locations.sql `shop.api_post_stock_locations_one`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:326 | B13: get a stock location | GET /admin/stock-locations/:id | COVERED | native/admin/catalog/locations.sql:73 `shop.api_locations_get`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:338 | B14: 404 when location not found | GET /admin/stock-locations/does-not-exist | COVERED | native/admin/catalog/locations.sql:73 `shop.api_locations_get` raises 404; tested in p14_deny_checks.blood (p14_wrong_tenant_stock_location_get) | -- |
| stock-location.spec.ts:352 | B15: delete stock location | DELETE /admin/stock-locations/:id | COVERED | native/admin/catalog/locations.sql `shop.api_delete_stock_locations_one`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:376 | B16: delete cascades associations | DELETE /admin/stock-locations/:id | COVERED | native/admin/catalog/locations.sql `shop.api_delete_stock_locations_one` cascades to sales channels; tested in locations.blood:3 | -- |
| stock-location.spec.ts:399 | B17: add sales channels | POST /admin/stock-locations/:id/sales-channels | COVERED | native/admin/catalog/locations.sql:358 `shop.api_fulfillmentcfg_location_channels`; tested in catalog/locations.blood:7 | -- |
| stock-location.spec.ts:421 | B18: remove sales channels | POST /admin/stock-locations/:id/sales-channels | COVERED | native/admin/catalog/locations.sql:358 `shop.api_fulfillmentcfg_location_channels`; tested in catalog/locations.blood:9 | -- |
| stock-location.spec.ts:435 | B19: create fulfillment set for location, cascade delete | POST+DELETE /admin/stock-locations/:id/fulfillment-sets | COVERED | native/admin/catalog/locations.sql:391 `shop.api_fulfillmentcfg_location_sets`; tested in locations.blood:3 | -- |
| stock-location.spec.ts:462 | B20: validation error on wrong input | POST /admin/stock-locations/:id/fulfillment-sets | COVERED | native/admin/catalog/locations.sql:391 `shop.api_fulfillmentcfg_location_sets` strict body check; tested in p14_read_checks.blood (p14_b20_invalid_fulfillment_set_input) | -- |
| stock-location/fulfillment-provider.spec.ts:35 | B21: add fulfillment provider | POST /admin/stock-locations/:id/fulfillment-providers | COVERED | native/admin/catalog/locations.sql:326 `shop.api_fulfillmentcfg_location_providers`; tested in catalog/locations.blood:7 | -- |
| stock-location/fulfillment-provider.spec.ts:51 | B22: remove fulfillment provider | POST /admin/stock-locations/:id/fulfillment-providers | COVERED | native/admin/catalog/locations.sql:326 `shop.api_fulfillmentcfg_location_providers`; tested in catalog/locations.blood:7 | -- |

## Cluster C - Admin shipping options lifecycle (20 active declarations, 2 skipped)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/admin/shipping-option.spec.ts:112 | C1: filter by stock_location_id (list) | POST+GET /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql:211 `shop.api_get_shipping_options` with stock_location_id; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:148 | C2: soft-deleted with with_deleted | POST+DELETE+GET /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql:211 `shop.api_get_shipping_options` supports with_deleted; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:192 | C3: filter by stock_location_id (retrieve) | POST+GET /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql:265 `shop.api_get_shipping_options_one` returns full shape; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:340 | C4: retrieve with metadata | POST+GET /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql:265 `shop.api_get_shipping_options_one` preserves metadata; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:390 | C5: missing required fields | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_write` validates required fields; tested in p14_read_checks.blood (p14_c5_missing_required_fields) and p14_sql_validate.sql | -- |
| shipping-option/admin/shipping-option.spec.ts:410 | C6: create shipping option | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql:596 `shop.api_post_shipping_options`; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:511 | C7: create with type_id | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql:596 `shop.api_post_shipping_options` accepts type_id; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:608 | C8: non-whitelisted price rule attribute | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_priced` validates rule attribute; tested in p14_read_checks.blood (p14_c8_invalid_price_rule_attribute) | -- |
| shipping-option/admin/shipping-option.spec.ts:646 | C9: non-whitelisted price rule operator | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_priced` validates operator enum; tested in p14_read_checks.blood (p14_c9_invalid_price_rule_operator) | -- |
| shipping-option/admin/shipping-option.spec.ts:684 | C10: string value in price rule | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_priced` validates numeric value; tested in p14_read_checks.blood (p14_c10_price_rule_string_value) | -- |
| shipping-option/admin/shipping-option.spec.ts:722 | C11: provider not enabled on location | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_write` validates provider; tested in p14_read_checks.blood (p14_c11_provider_not_enabled) | -- |
| shipping-option/admin/shipping-option.spec.ts:757 | C12: both type and type_id missing | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_write` enforces type exclusivity; tested in p14_read_checks.blood (p14_c12_c13_type_exclusivity) | -- |
| shipping-option/admin/shipping-option.spec.ts:787 | C13: both type and type_id defined | POST /admin/shipping-options | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_write` enforces type exclusivity; tested in p14_read_checks.blood (p14_c12_c13_type_exclusivity) | -- |
| shipping-option/admin/shipping-option.spec.ts:825 | C14: update shipping option | POST /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql:601 `shop.api_post_shipping_options_one`; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:1005 | C15: update with type_id | POST /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql:601 `shop.api_post_shipping_options_one` accepts type_id; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:1073 | C16: update without type | POST /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql:601 `shop.api_post_shipping_options_one` allows type omission; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:1134 | C17: provider not on service location (update) | POST /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_write` validates provider on update; tested in p14_read_checks.blood (p14_c17_provider_not_on_location) | -- |
| shipping-option/admin/shipping-option.spec.ts:1185 | C18: both type and type_id on update | POST /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql `shop.shipping_option_write` enforces exclusivity on update; tested in p14_read_checks.blood (p14_c18_update_both_type_and_type_id) | -- |
| shipping-option/admin/shipping-option.spec.ts:1243 | C19: delete shipping option | POST+DELETE+GET /admin/shipping-options/:id | COVERED | native/admin/shipping/19_options.sql:606 `shop.api_delete_shipping_options_one`; tested in options.blood:7 | -- |
| shipping-option/admin/shipping-option.spec.ts:1342 | C21: rules batch on nonexistent option | POST /admin/shipping-options/does-not-exist/rules/batch | COVERED | native/admin/shipping/19_options.sql:687 `shop.api_shippingrules_batch` validates option existence; tested in p14_read_checks.blood (p14_c21_rules_batch_nonexistent_option) | -- |

## Cluster D - Storefront shipping options listing (4 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/store/shipping-option.spec.ts:209 | D1: get shipping options for cart | GET /store/shipping-options?cart_id=... | PARTIAL | native/sql/67_delivery.sql:464 `shop.options_list` returns options with amount; basic contract verified but region-resolved amount and tax_inclusive flag need cart-state integration test | End-to-end cart creation with region switch to verify amount=500, is_tax_inclusive=true, calculated_price fields |
| shipping-option/store/shipping-option.spec.ts:280 | D2: prices based on cart total | GET /store/shipping-options?cart_id=... | PARTIAL | native/sql/67_delivery.sql:74 `shop.delivery_options` evaluates item_total rules; needs cart with qty 100 to verify amount=0 free shipping | Cart with 100 items to trigger item_total>2000 rule yielding free shipping |
| shipping-option/store/shipping-option.spec.ts:323 | D3: cart_id required | GET /store/shipping-options | COVERED | native/sql/67_delivery.sql:464 `shop.options_list` validates cart_id; tested in p14_read_checks.blood (p14_d1_d3_store_shipping_options) and p14_sql_validate.sql `shop.p14_store_shipping_options_query_validate` | -- |
| shipping-option/store/shipping-option.spec.ts:680 | D4: insufficient_inventory flag | GET /store/shipping-options?cart_id=... | PARTIAL | native/sql/67_delivery.sql `shop.delivery_options` computes inventory flag; needs cart with line items and stock levels to verify true/false across options | Cart with items exceeding stock to verify insufficient_inventory=true |

## Cluster E - Storefront calculated shipping options (12 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/store/shipping-option-calculated.spec.ts:268 | E1: calculated and flat rate listing | GET /store/shipping-options?cart_id=... | PARTIAL | native/sql/67_delivery.sql:464 `shop.options_list` returns both flat and calculated; response shape needs verification for calculated_price=null on calculated options | Verify calculated options have calculated_price=null and empty prices in list response |
| shipping-option/store/shipping-option-calculated.spec.ts:323 | E2: fetch pricing for calculated | POST /store/shipping-options/:id/calculate | PARTIAL | native/sql/67_delivery.sql:500 `shop.calculate` returns calculated amount; provider-specific pricing logic differs from Medusa test provider formula (1.5 * qty * currency_rate) | Match Medusa test provider pricing formula or verify with real provider |
| shipping-option/store/shipping-option-calculated.spec.ts:366 | E3: cart currency pass-through | POST /store/shipping-options/:id/calculate + POST /store/carts/:id/shipping-methods | PARTIAL | native/sql/67_delivery.sql:500 `shop.calculate` uses cart currency; currency rate multiplication not verified | Verify DKK rate pass-through yields amount=6 for 2 items at 1.5 rate |
| shipping-option/store/shipping-option-calculated.spec.ts:418 | E4: add shipping method with calculated price | POST /store/carts/:id/shipping-methods | PARTIAL | Cart shipping method addition is handled by cart module, not p14 shipping; amount propagation from calculate to cart needs verification | End-to-end test: add method, verify cart shipping_total matches calculated amount |
| shipping-option/store/shipping-option-calculated.spec.ts:493 | E5: recompute promotion adjustments after shipping price change | POST /admin/promotions + POST /store/carts/:id/shipping-methods + POST /store/carts/:id/line-items | PARTIAL | Promotion recomputation is cart/pricing module behavior; not implemented in shipping layer | Implement promotion adjustment recomputation when shipping price changes due to item update |
| shipping-option/store/shipping-option-calculated.spec.ts:695 | E6: per-location item pricing for calculated options | POST /store/carts/:id/shipping-methods | PARTIAL | native/sql/67_delivery.sql calculates from total cart items matching profile, not per-location | Change calculation to scope items by their stock location, not just shipping profile |
| shipping-option/store/shipping-option-calculated.spec.ts:752 | E7: per-location pricing when options added in one call | POST /store/carts/:id/shipping-methods | PARTIAL | Same as E6 - native calculates from profile-wide items | Same as E6 |
| shipping-option/store/shipping-option-calculated.spec.ts:796 | E8: calculate endpoint per-location pricing | POST /store/shipping-options/:id/calculate | PARTIAL | native/sql/67_delivery.sql:500 `shop.calculate` does not scope by location | Add location-scoped pricing to calculate function |
| shipping-option/store/shipping-option-calculated.spec.ts:832 | E9: stock location without fulfillment sets | GET /store/shipping-options?cart_id=... | PARTIAL | native/sql/67_delivery.sql:464 `shop.options_list` returns location data; fulfillment set exclusion not verified | Verify option response includes stock_location but not location.fulfillment_sets |
| shipping-option/store/shipping-option-calculated.spec.ts:918 | E10: hook forwarding on calculate | POST /store/shipping-options/:id/calculate | PARTIAL | No hook mechanism exists in native calculate path | Implement provider hook interface for calculated pricing |
| shipping-option/store/shipping-option-calculated.spec.ts:940 | E11: hook forwarding on add method | POST /store/carts/:id/shipping-methods | PARTIAL | No hook mechanism exists in cart shipping method path | Implement hook forwarding in cart shipping method addition |
| shipping-option/store/shipping-option-calculated.spec.ts:970 | E12: price untouched when hook returns nothing | POST /store/shipping-options/:id/calculate | PARTIAL | No hook mechanism exists; default pricing applies but not via hook contract | Implement hook contract with undefined-result pass-through |

## Cluster F - Storefront shipping option translations (3 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/store/shipping-option-translation.spec.ts:219 | F1: translated name with cart locale | GET /store/shipping-options?cart_id=... | PARTIAL | native/sql/67_delivery.sql:464 `shop.options_list` calls `shop.cart_translation`; translation lookup exists but end-to-end locale-driven name replacement not verified | Seed translations via /admin/translations/batch, create cart with locale fr-FR, verify name matches |
| shipping-option/store/shipping-option-translation.spec.ts:255 | F2: translated name on locale switch | POST /store/carts/:id + GET /store/shipping-options | PARTIAL | `shop.cart_translation` is called per-request; locale switch behavior not tested | Update cart locale from fr-FR to de-DE, verify name changes accordingly |
| shipping-option/store/shipping-option-translation.spec.ts:306 | F3: original name when no translation | GET /store/shipping-options?cart_id=... | PARTIAL | `shop.cart_translation` fallback to original name not verified | Create cart with locale ja-JP (no translation seeded), verify original name returned |

## Cluster G - Shipping option types (4 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option-type/admin/shipping-option-type.spec.ts:47 | G1: list shipping option types | GET /admin/shipping-option-types | COVERED | native/admin/shipping/10_profiles.sql:133 `shop.api_get_shipping_option_types`; tested in profiles.blood:15 `shipping_profiles_types()` | -- |
| shipping-option-type/admin/shipping-option-type.spec.ts:73 | G2: free text search | GET /admin/shipping-option-types?q=st1 | COVERED | native/admin/shipping/10_profiles.sql:133 `shop.api_get_shipping_option_types` with q filter; tested in profiles.blood:15 | -- |
| shipping-option-type/admin/shipping-option-type.spec.ts:93 | G3: code filter | GET /admin/shipping-option-types?code=test1 | COVERED | native/admin/shipping/10_profiles.sql:133 `shop.api_get_shipping_option_types` with code filter; tested in profiles.blood:15 | -- |
| shipping-option-type/admin/shipping-option-type.spec.ts:115 | G4: get shipping option type | GET /admin/shipping-option-types/:id | COVERED | native/admin/shipping/10_profiles.sql:183 `shop.api_get_shipping_option_types_one`; tested in profiles.blood:15 | -- |

## Cluster H - Shipping profiles lifecycle (1 declaration)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-profile/admin/shipping-profile.spec.ts:19 | H1: full CRUD lifecycle | POST+GET+GET+POST+DELETE+GET /admin/shipping-profiles | COVERED | native/admin/shipping/10_profiles.sql:38,53,114,119 `shop.api_profiles_list/get/create`+`shop.api_post_shipping_profiles_one`+`shop.api_delete_shipping_profiles_one`; tested in profiles.blood:53 `shipping_profiles()` | -- |

## Summary

| Status | Count | Declarations |
|--------|-------|--------------|
| COVERED | 53 | A1-A5, B1-B22, C1-C19, C21, D3, G1-G4, H1 |
| PARTIAL | 18 | D1, D2, D4, E1-E12, F1-F3 |
| MISSING | 2 | A6, A7 |
| **Total** | **73** | |
