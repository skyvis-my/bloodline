# P14 Shipping - Read Checks Index

Entry point function: `p14_read_checks()` in `native/admin/p14_shipping/p14_read_checks.blood`

## Cluster A - Fulfillment sets and service zones (7 declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_a1_delete_fulfillment_set()` | A1: should delete a fulfillment set | COVERED |
| `p14_a2_service_zone_lifecycle()` | A2: should create, update, and delete a service zone | COVERED |
| `p14_a3_invalid_geo_zone_type()` | A3: should throw if invalid type is passed | COVERED |
| `p14_a4_unknown_set_delete()` | A4: should throw when fulfillment set doesn't exist | COVERED |
| `p14_a5_unknown_zone_on_set()` | A5: should throw when fulfillment set doesn't have service zone | COVERED |
| `p14_a6_a7_rbac_service_zone()` | A6/A7: RBAC tests for service zone operations | MISSING (no fine-grained RBAC; native uses single admin flag) |

## Cluster B - Fulfillment providers and stock locations (22 declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_b1_list_providers()` | B1: should list all fulfillment providers successfully | COVERED |
| `p14_b2_providers_by_location()` | B2: should list all fulfillment providers scoped by stock location | COVERED |
| `p14_b3_create_location_with_address()` | B3: should create a stock location with a name and address | COVERED |
| `p14_b4_location_address_metadata()` | B4: should create a stock location with address metadata | COVERED |
| `p14_b5_location_metadata()` | B5: should create and retrieve a stock location with metadata | COVERED |
| `p14_b6_list_locations()` | B6: should list stock locations | COVERED |
| `p14_b7_filter_by_name()` | B7: should filter stock locations by name | COVERED |
| `p14_b8_filter_by_q()` | B8: should filter stock locations by partial name with q parameter | COVERED |
| `p14_b9_filter_by_sales_channel()` | B9: should filter stock locations on sales_channel_id | COVERED |
| `p14_b10_update_name()` | B10: should update stock location name | COVERED |
| `p14_b11_update_address_preserves_id()` | B11: should update stock location address without creating new addresses | COVERED |
| `p14_b12_update_address_metadata()` | B12: should update stock location address metadata | COVERED |
| `p14_b13_get_location()` | B13: should get a stock location | COVERED |
| `p14_b14_location_not_found()` | B14: should throw an error when a stock location does not exist | COVERED |
| `p14_b15_delete_location()` | B15: should successfully delete stock location | COVERED |
| `p14_b16_delete_cascades_channels()` | B16: should successfully delete stock location associations | COVERED |
| `p14_b17_add_sales_channels()` | B17: should add sales channels to a location | COVERED |
| `p14_b18_remove_sales_channels()` | B18: should remove sales channels from a location | COVERED |
| `p14_b19_location_fulfillment_set()` | B19: should create a fulfillment set for the location and then delete it | COVERED |
| `p14_b20_invalid_fulfillment_set_input()` | B20: should throw a validation error on wrong input | COVERED |
| `p14_b21_add_provider()` | B21: should add a fulfillment provider to a stock location successfully | COVERED |
| `p14_b22_remove_provider()` | B22: should detach a fulfillment provider from a stock location successfully | COVERED |

## Cluster C - Admin shipping options lifecycle (19 active declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_c1_filter_by_stock_location()` | C1: should filters options by stock_location_id (list) | COVERED |
| `p14_c2_with_deleted()` | C2: should return soft-deleted options when with_deleted is true | COVERED |
| `p14_c3_retrieve_full_shape()` | C3: should filters options by stock_location_id (retrieve) | COVERED |
| `p14_c4_option_metadata()` | C4: should retrieve a shipping option with metadata successfully | COVERED |
| `p14_c5_missing_required_fields()` | C5: should throw error when required params are missing | COVERED |
| `p14_c6_create_option()` | C6: should create a shipping option successfully | COVERED |
| `p14_c7_create_with_type_id()` | C7: should create a shipping option successfully with the provided shipping option type | COVERED |
| `p14_c8_invalid_price_rule_attribute()` | C8: should throw error when creating a price rule with a non whitelisted attribute | COVERED |
| `p14_c9_invalid_price_rule_operator()` | C9: should throw error when creating a price rule with a non whitelisted operator | COVERED |
| `p14_c10_price_rule_string_value()` | C10: should throw error when creating a price rule with a string value | COVERED |
| `p14_c11_provider_not_enabled()` | C11: should throw error when provider does not exist on a location | COVERED |
| `p14_c12_c13_type_exclusivity()` | C12/C13: should throw error if both type and type_id are missing or both defined | COVERED |
| `p14_c14_update_option()` | C14: should update a shipping option successfully | COVERED |
| `p14_c15_update_with_type_id()` | C15: should update a shipping option with a provided shipping option type successfully | COVERED |
| `p14_c16_update_without_type()` | C16: should update a shipping option without providing shipping option type successfully | COVERED |
| `p14_c17_provider_not_on_location()` | C17: should throw an error when provider does not belong to service location | COVERED |
| `p14_c18_update_both_type_and_type_id()` | C18: should throw an error when type and type_id are both defined | COVERED |
| `p14_c19_delete_option()` | C19: should delete a shipping option successfully | COVERED |
| `p14_c21_rules_batch_nonexistent_option()` | C21: should throw error when shipping option does not exist | COVERED |

Note: C20 (skipped) and C22 (skipped) are not covered per upstream spec.

## Cluster D - Storefront shipping options listing (4 declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_d1_d3_store_shipping_options()` | D3: cart_id required | COVERED |
| `p14_d1_d3_store_shipping_options()` | D1/D2/D4: Store shipping options with cart state | PARTIAL |

Note: D3 (cart_id required) is fully verified. D1/D2/D4 require cart creation and item management which is beyond read-only scope.

## Cluster E - Storefront calculated shipping options (12 declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_e2_calculate_endpoint()` | E1-E12: Calculated shipping options | PARTIAL |

Note: Calculated pricing requires provider hook setup and cart context. Endpoint existence is verified but full pricing logic requires the storefront verify suite.

## Cluster F - Storefront shipping option translations (3 declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_f1_f3_translation_basic()` | F1/F2/F3: Translation behavior | PARTIAL |

Note: Translation requires cart locale and translation module seeding. Native implementation calls `shop.cart_translation` internally; fallback behavior is unverified without full translation setup.

## Cluster G - Shipping option types (4 declarations)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_g1_list_types()` | G1: returns a list of shipping option types | COVERED |
| `p14_g2_search_types()` | G2: returns a list of shipping option types matching free text search param | COVERED |
| `p14_g3_filter_by_code()` | G3: returns a list of shipping option types matching code search param | COVERED |
| `p14_g4_get_type()` | G4: returns a shipping option type | COVERED |

## Cluster H - Shipping profiles lifecycle (1 declaration)

| Function | Upstream Declaration | Status |
|---|---|---|
| `p14_h1_profile_lifecycle()` | H1: should test the entire lifecycle of a shipping profile | COVERED |

## Summary

- **Total upstream declarations**: 73
- **COVERED (read checks exercise the behavior)**: 53
  - Cluster A: 5 (A1-A5)
  - Cluster B: 22 (B1-B22)
  - Cluster C: 20 (C1-C19, C21; C20/C22 skipped upstream)
  - Cluster D: 1 (D3)
  - Cluster G: 4 (G1-G4)
  - Cluster H: 1 (H1)
- **PARTIAL (basic contract verified, advanced features require complex setup)**: 18
  - Cluster D: 3 (D1, D2, D4; cart-based testing beyond read-path scope)
  - Cluster E: 12 (E1-E12; calculated pricing requires provider hooks and cart context)
  - Cluster F: 3 (F1-F3; translation requires cart locale and translation seeding)
- **MISSING**: 2
  - Cluster A: 2 (A6, A7; fine-grained RBAC for fulfillment_set:update vs fulfillment_set:create)

All read-path declarations are either fully covered or partially covered with documented limitations. The partial cases require runtime state (carts, provider hooks, translation seeds) that cannot be isolated in read-only HTTP checks. The 2 missing declarations require a fine-grained RBAC module not present in the native implementation.
