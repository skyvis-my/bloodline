# p14 upstream contracts - Fulfillment sets, providers, stock locations, shipping options and profiles

Pinned Medusa 2.25.6 integration specs under `/tmp/medusa-ref/integration-tests/http/__tests__` and route handlers under `/tmp/medusa-ref/packages/medusa/src/api`. 73 active declarations plus 2 skipped, grouped by behavior cluster. Amounts in Medusa specs are minor units (cents) unless noted.

## Cluster A - Fulfillment sets and service zones (8 declarations)

Spec: `fulfillment/admin/fulfillment-sets.spec.ts` (5 active) and `fulfillment/admin/fulfillment-sets-rbac.spec.ts` (2 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| A1 | 43 | should delete a fulfillment set | DELETE | /admin/fulfillment-sets/:id | - | `{ id, object: "fulfillment_set", deleted: true }` | 200 |
| A2 | 58 | should create, update, and delete a service zone for a fulfillment set | POST / POST / DELETE / GET | /admin/fulfillment-sets/:id/service-zones, /admin/fulfillment-sets/:id/service-zones/:zone_id | Create `{ name, geo_zones: [{country_code, type}, {country_code, type, province_code}, {country_code, type: "city", city, province_code}, {country_code, type: "zip", city, province_code, postal_expression: {type, exp}}] }`; Update `{ name, geo_zones: [{id, country_code, type}, {country_code, type}] }` | Create/Update `{ fulfillment_set: { name, type, service_zones: [{ name, fulfillment_set_id, geo_zones: [...] }] } }`; Delete `{ id, object: "service_zone", deleted: true, parent: { id } }`; Get after delete 404 | 200/200/200/404 |
| A3 | 237 | should throw if invalid type is passed | POST | /admin/fulfillment-sets/:id/service-zones | `{ name, geo_zones: [..., {type: "region", ...}, {type: "zip", postal_expression: {}}] }` | `{ message: "Invalid request: Field 'geo_zones, 2, type' is required" }` | 400 |
| A4 | 301 | should throw when fulfillment set doesn't exist | DELETE | /admin/fulfillment-sets/foo/service-zones/bar | - | `{ message: "FulfillmentSet with id: foo was not found" }` | 404 |
| A5 | 315 | should throw when fulfillment set doesn't have service zone | DELETE | /admin/fulfillment-sets/:id/service-zones/foo | - | `{ message: "Service zone with id: foo not found on fulfillment set" }` | 404 |
| A6 | 87 | forbids adding a service zone without fulfillment_set:update | POST | /admin/fulfillment-sets/:id/service-zones | `{ name: "EU", geo_zones: [{type: "country", country_code: "fr"}] }` | - | 403 |
| A7 | 99 | allows adding a service zone with fulfillment_set:update | POST | /admin/fulfillment-sets/:id/service-zones | same as A6 | `{ fulfillment_set: { service_zones: [{ name: "EU" }] } }` | 200 |

Notes: A2 is a single `it` block that chains create/update/delete/get; each sub-call has its own contract. Geo-zone `type` is a discriminated union of `country`, `province`, `city`, `zip`. `zip` requires `postal_expression` with `{ type, exp }` shape. RBAC tests (A6/A7) use a second tenant with only `fulfillment_set:update` policy.

## Cluster B - Fulfillment providers and stock locations (22 declarations)

Spec: `fulfillment/admin/fulfillment-provider.spec.ts` (2 active) and `stock-location/admin/stock-location.spec.ts` (18 active) and `stock-location/admin/fulfillment-provider.spec.ts` (2 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| B1 | 29 | should list all fulfillment providers successfully | GET | /admin/fulfillment-providers | - | `{ fulfillment_providers: [{ id: "manual_test-provider", is_enabled: true }, { id: "manual-calculated_test-provider-calculated", is_enabled: true }] }` | 200 |
| B2 | 50 | should list all fulfillment providers scoped by stock location | GET | /admin/fulfillment-providers?stock_location_id=... | - | Empty array before linking; `[{ id: "manual_test-provider", is_enabled: true }]` after POST /admin/stock-locations/:id/fulfillment-providers `{ add: [...] }` | 200 |
| B3 | 73 | should create a stock location with a name and address | POST | /admin/stock-locations | `{ name, address: { address_1, country_code } }` | `{ stock_location: { name, address: { address_1, country_code } } }` | 200 |
| B4 | 98 | should create a stock location with address metadata | POST | /admin/stock-locations | `{ name, address: { address_1, country_code, metadata: { internal_id, gate_code } } }` | `{ stock_location: { name, address: { ..., metadata } } }` | 200 |
| B5 | 131 | should create and retrieve a stock location with metadata | POST then GET | /admin/stock-locations, /admin/stock-locations/:id | `{ name, metadata, address }` | Create returns `{ stock_location: { name, metadata } }`; Get returns `{ stock_location: { id, metadata } }` | 200 |
| B6 | 174 | should list stock locations | GET | /admin/stock-locations | - | `{ stock_locations: [location1, location2] }` | 200 |
| B7 | 187 | should filter stock locations by name | GET | /admin/stock-locations?name=Test%20Location%201 | - | `{ stock_locations: [location1] }` | 200 |
| B8 | 199 | should filter stock locations by partial name with q parameter | GET | /admin/stock-locations?q=ation%201 | - | `{ stock_locations: [location1] }` | 200 |
| B9 | 211 | should filter stock locations on sales_channel_id | GET | /admin/stock-locations?sales_channel_id=... | - | `{ stock_locations: [location1] }` after POST /admin/stock-locations/:id/sales-channels `{ add: [sc.id] }` | 200 |
| B10 | 233 | should update stock location name | POST | /admin/stock-locations/:id | `{ name: "new name" }` | `{ stock_location: { name: "new name" } }` | 200 |
| B11 | 245 | should update stock location address without creating new addresses | POST (twice) | /admin/stock-locations/:id | `{ name, address: { address_1, country_code } }` | Address `id` is preserved across updates | 200 |
| B12 | 297 | should update stock location address metadata | POST | /admin/stock-locations/:id | `{ address: { address_1, country_code, metadata } }` | `{ stock_location: { address: { ..., metadata } } }` | 200 |
| B13 | 326 | should get a stock location | GET | /admin/stock-locations/:id | - | `{ stock_location: { id, name } }` | 200 |
| B14 | 338 | should throw an error when a stock location does not exist | GET | /admin/stock-locations/does-not-exist | - | `{ message: "Stock location with id: does-not-exist was not found" }` | 404 |
| B15 | 352 | should successfully delete stock location | DELETE then GET | /admin/stock-locations/:id | - | `{ id, object: "stock_location", deleted: true }`; subsequent list excludes it | 200 |
| B16 | 376 | should successfully delete stock location associations | DELETE | /admin/stock-locations/:id | - | After delete, GET /admin/sales-channels/:id?fields=*stock_locations returns `stock_locations: []` | 200 |
| B17 | 399 | should add sales channels to a location | POST | /admin/stock-locations/:id/sales-channels?fields=*sales_channels | `{ add: [sc.id] }` | `{ stock_location: { sales_channels: [1 item] } }` | 200 |
| B18 | 421 | should remove sales channels from a location | POST | /admin/stock-locations/:id/sales-channels?fields=*sales_channels | `{ remove: [sc.id] }` | `{ stock_location: { sales_channels: [1 item] } }` (down from 2) | 200 |
| B19 | 435 | should create a fulfillment set for the location and then delete it and its associations | POST then DELETE | /admin/stock-locations/:id/fulfillment-sets?fields=id,*fulfillment_sets | `{ name, type: "shipping" }` | `{ stock_location: { fulfillment_sets: [{ id }] } }`; after location delete, module lists 0 sets | 200 |
| B20 | 462 | should throw a validation error on wrong input | POST | /admin/stock-locations/:id/fulfillment-sets?fields=id,*fulfillment_sets | `{ name, type, foo: "bar" }` | `{ message: "Invalid request: Unrecognized fields: 'foo'" }` | 400 |
| B21 | 35 | should add a fulfillment provider to a stock location successfully | POST | /admin/stock-locations/:id/fulfillment-providers?fields=id,*fulfillment_providers | `{ add: ["manual_test-provider"] }` | `{ stock_location: { fulfillment_providers: [{ id: "manual_test-provider", is_enabled: true }] } }` | 200 |
| B22 | 51 | should detach a fulfillment provider from a stock location successfully | POST | /admin/stock-locations/:id/fulfillment-providers?fields=id,*fulfillment_providers | `{ remove: ["manual_test-provider"] }` | `{ stock_location: { fulfillment_providers: [] } }` | 200 |

Notes: Stock-location list supports `q`, `name`, `sales_channel_id` filters. Address updates reuse the same address row (idempotent `id`). Deleting a location cascades to fulfillment sets and sales-channel links.

## Cluster C - Admin shipping options lifecycle (22 declarations, 2 skipped)

Spec: `shipping-option/admin/shipping-option.spec.ts` (20 active + 2 skipped).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| C1 | 112 | should filters options by stock_location_id (list) | POST then GET | /admin/shipping-options, /admin/shipping-options?stock_location_id=... | Create `{ name, service_zone_id, shipping_profile_id, provider_id, price_type: "flat", type: {label, description, code}, prices: [{currency_code, amount}] }` | List returns 1 option for matching location, 0 for another | 200 |
| C2 | 148 | should return soft-deleted options when with_deleted is true | POST / DELETE / GET | /admin/shipping-options, /admin/shipping-options/:id, /admin/shipping-options?id=...&with_deleted=true&fields=id,deleted_at | - | Without `with_deleted`: empty list; with `with_deleted=true`: `[{ id, deleted_at }]` | 200 |
| C3 | 192 | should filters options by stock_location_id (retrieve) | POST then GET | /admin/shipping-options, /admin/shipping-options/:id | Create with `prices: [{currency_code, amount}, {currency_code, amount, rules: [{attribute: "item_total", operator: "gte"/"lte", value}]}]` | Retrieve returns full shape including `prices` with `raw_amount: {precision, value}`, `rules_count`, `price_rules`, `provider: {id, is_enabled}`, `service_zone: {id, name, fulfillment_set, fulfillment_set_id, metadata, created_at, updated_at, deleted_at}`, `shipping_profile: {...}`, `type: {code, description, id, label, ...}`, `data: null`, `metadata: null` | 200 |
| C4 | 340 | should retrieve a shipping option with metadata successfully | POST then GET | /admin/shipping-options, /admin/shipping-options/:id | Create with `metadata: {priority, tracking, carrier, specialHandling}` | Retrieve returns `metadata` preserved | 200 |
| C5 | 390 | should throw error when required params are missing | POST | /admin/shipping-options | `{ name }` only | `{ type: "invalid_data", message: "Invalid request: Field 'service_zone_id' is required; Field 'shipping_profile_id' is required; Field 'price_type' is required" }` | 400 |
| C6 | 410 | should create a shipping option successfully | POST | /admin/shipping-options | `{ name, service_zone_id, shipping_profile_id, provider_id, price_type, type: {...}, prices: [{currency_code, amount}, {region_id, amount}, {region_id, amount, rules: [{attribute, operator, value}]}], rules: [{operator, attribute, value}] }` | `{ shipping_option: { id, name, provider, price_type, type, service_zone_id, shipping_profile_id, prices: [{id, currency_code, amount}, {id, currency_code (resolved from region), amount}, {id, currency_code, amount, rules_count: 2, price_rules: [{attribute, operator, value}, {attribute: "region_id", operator: "eq", value: region.id}]}], rules: [{id, operator, attribute, value}] } }` | 200 |
| C7 | 511 | should create a shipping option successfully with the provided shipping option type | POST | /admin/shipping-options | Same as C6 but uses `type_id` instead of `type` | `type: { id: type.id, label, description, code }` | 200 |
| C8 | 608 | should throw error when creating a price rule with a non white listed attribute | POST | /admin/shipping-options | prices with `rules: [{attribute: "not_whitelisted", operator: "gte", value: 100}]` | 400 |
| C9 | 646 | should throw error when creating a price rule with a non white listed operator | POST | /admin/shipping-options | prices with `rules: [{attribute: "item_total", operator: "not_whitelisted", value: 100}]` | 400 |
| C10 | 684 | should throw error when creating a price rule with a string value | POST | /admin/shipping-options | prices with `rules: [{attribute: "item_total", operator: "gt", value: "string"}]` | 400 |
| C11 | 722 | should throw error when provider does not exist on a location | POST | /admin/shipping-options | `provider_id: "does-not-exist"` | `{ message: "Providers (does-not-exist) are not enabled for the service location" }` | 400 |
| C12 | 757 | should throw error if both type and type_id are missing | POST | /admin/shipping-options | no `type` and no `type_id` | `{ message: "Invalid request: Exactly one of 'type' or 'type_id' must be provided, but not both" }` | 400 |
| C13 | 787 | should throw error if both type and type_id are defined | POST | /admin/shipping-options | both `type` and `type_id` set | same message as C12 | 400 |
| C14 | 825 | should update a shipping option successfully | POST then POST | /admin/shipping-options/:id | Update `{ name, provider_id, price_type, prices: [{currency_code, amount}, {id, amount}, {currency_code, amount, rules}], rules: [{id, operator, attribute, value} (untouched), {id, ...} (updated), {...} (created)] }` | `{ shipping_option: { prices: [3 items], rules: [3 items], ... } }` | 200 |
| C15 | 1005 | should update a shipping option with a provided shipping option type successfully | POST then POST | /admin/shipping-options/:id | Update `{ name, type_id }` | `type: { id: type.id, label, description, code }` | 200 |
| C16 | 1073 | should update a shipping option without providing shipping option type successfully | POST then POST | /admin/shipping-options/:id | Update `{ name }` only | `{ shipping_option: { id, name: "Updated..." } }` | 200 |
| C17 | 1134 | should throw an error when provider does not belong to service location | POST then POST | /admin/shipping-options/:id | Update `{ provider_id: "another_test-provider" }` | `{ message: "Providers (another_test-provider) are not enabled for the service location" }` | 400 |
| C18 | 1185 | should throw an error when type and type_id are both defined | POST then POST | /admin/shipping-options/:id | Update `{ type, type_id }` | `{ message: "Invalid request: Only one of 'type' or 'type_id' can be provided" }` | 400 |
| C19 | 1243 | should delete a shipping option successfully | POST then DELETE then GET | /admin/shipping-options, /admin/shipping-options/:id | - | After delete, list returns 0 options | 200 |
| C20 | 1291 | (skipped) should throw error when required params are missing (rules batch) | POST | /admin/shipping-options/:id/rules/batch | `{ create: [{operator, value}] }` (no attribute) | `{ type: "invalid_data", message: "attribute must be a string, attribute should not be empty" }` | 400 |
| C21 | 1342 | should throw error when shipping option does not exist | POST | /admin/shipping-options/does-not-exist/rules/batch | `{ create: [{attribute, operator, value}] }` | `{ type: "not_found", message: "You tried to set relationship shipping_option_id: does-not-exist, but such entity does not exist" }` | 404 |
| C22 | 1363 | (skipped) should add rules to a shipping option successfully | POST | /admin/shipping-options/:id/rules/batch | `{ create: [{operator, attribute, value}] }` | 200; subsequent GET shows both old and new rules | 200 |

Notes: Admin shipping-option create accepts either inline `type` object or existing `type_id`, never both. Prices can be currency-based or region-based; region-based prices resolve `currency_code` from the region and gain an implicit `region_id` rule. Price rules support `item_total` attribute with numeric operators `gt`/`gte`/`lte`/`lt`. Option-level rules use `RuleOperator` enum (`eq`, etc.). Update supports mixed create/update/delete of prices and rules via `id` presence. `with_deleted=true` query param surfaces soft-deleted rows.

## Cluster D - Storefront shipping options listing (4 declarations)

Spec: `shipping-option/store/shipping-option.spec.ts` (4 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| D1 | 209 | should get shipping options for a cart successfully | POST /store/carts then GET /store/shipping-options?cart_id=... | /store/shipping-options | - | `{ shipping_options: [{ id, name, price_type, amount, calculated_price: { calculated_amount } }] }`; region switch returns `amount: 500`, `is_tax_inclusive: true`, `calculated_price: { calculated_amount, is_calculated_price_tax_inclusive: true }` | 200 |
| D2 | 280 | should return prices based on cart total | POST /store/carts (qty 100) then GET | /store/shipping-options?cart_id=... | - | Option with `item_total > 2000` rule yields `amount: 0` (free shipping) | 200 |
| D3 | 323 | should throw error when cart_id is not passed as a parameter | GET | /store/shipping-options | - | `{ type: "invalid_data", message: "Invalid request: Field 'cart_id' is required" }` | 400 (implied) |
| D4 | 680 | should get shipping options for a cart with insufficient inventory flag set correctly | POST /store/carts then GET | /store/shipping-options?cart_id=... | - | `{ shipping_options: [{ id, name, amount, insufficient_inventory: false/true }] }` across 3 options | 200 |

Notes: Store list resolves the cart's region, currency, tax-inclusive flag and item-total rules to pick the matching price. `insufficient_inventory` flag compares cart line quantities to location stock.

## Cluster E - Storefront calculated shipping options (12 declarations)

Spec: `shipping-option/store/shipping-option-calculated.spec.ts` (12 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| E1 | 268 | should get calculated and flat rate shipping options for a cart successfully | GET | /store/shipping-options?cart_id=... | - | `{ shipping_options: [flat: {id, name, price_type: "flat", amount, is_tax_inclusive, provider_id, calculated_price: {calculated_amount, is_calculated_price_tax_inclusive}}, calculated: {id, name, price_type: "calculated", provider_id, calculated_price: null, prices: []}] }` | 200 |
| E2 | 323 | should get fetch pricing for calculated shipping options | POST | /store/shipping-options/:id/calculate?fields=+provider_id | `{ cart_id, data: { pin_id: "test" } }` | `{ shipping_option: { id, name, price_type, provider_id, calculated_price: { calculated_amount: 3, is_calculated_price_tax_inclusive: false }, amount: 3 } }` | 200 |
| E3 | 366 | should pass the cart's currency to the provider in both the calculate and the add path | POST / POST | /store/shipping-options/:id/calculate, /store/carts/:id/shipping-methods?fields=*shipping_methods | Calculate `{ cart_id, data }`; Add `{ option_id, data }` | Calculate `amount: 6` (2 items * 1.5 * dkk rate 2); Add `shipping_methods: [{ shipping_option_id, amount: 6 }]` | 200 |
| E4 | 418 | should add shipping method with calculated price to cart | POST / POST | /store/carts/:id/shipping-methods?fields=*shipping_methods, /store/carts/:id/line-items?fields=*shipping_methods | Add `{ option_id, data }`; then add line item | Add returns `{ cart: { id, shipping_methods: [{ shipping_option_id, amount: 3, is_tax_inclusive: false, data }], shipping_total: 3 } }`; after line-item update `amount: 4.5`, `shipping_subtotal: 4.5` | 200 |
| E5 | 493 | should recompute shipping promotion adjustments after shipping price changes due to item update | POST / POST / POST | /admin/promotions, /store/carts/:id/shipping-methods, /store/carts/:id/line-items | Promotion `{ code, type: "standard", status: "active", is_automatic: true, application_method: { type: "percentage", target_type: "shipping_methods", allocation: "each", value: 100 } }` | Cart shows `shipping_methods: [{ amount: 3, adjustments: [{code, amount: 3}] }], shipping_total: 0`; after line-item update `amount: 4.5, adjustments: [{code, amount: 4.5}]` | 200 |
| E6 | 695 | POST /store/carts/:id/shipping-methods prices each calculated option from only its own location's items | POST | /store/carts/:id/shipping-methods | multi-profile setup | Each calculated option's price reflects only items from its own location | 200 |
| E7 | 752 | POST /store/carts/:id/shipping-methods prices each option from its own profile's items when added in one call | POST | /store/carts/:id/shipping-methods | multi-profile setup | Same as E6 but options added in one call | 200 |
| E8 | 796 | POST /store/shipping-options/:id/calculate prices each option from only its own location's items | POST | /store/shipping-options/:id/calculate | multi-profile setup | Per-location pricing | 200 |
| E9 | 832 | should set each option's stock location without the location's fulfillment sets | GET | /store/shipping-options?cart_id=... | - | Each option carries its stock location but not the location's fulfillment sets | 200 |
| E10 | 918 | forwards the hook result to the provider on the calculate route | POST | /store/shipping-options/:id/calculate | hook-enabled setup | Provider receives hook-derived data | 200 |
| E11 | 940 | forwards the hook result to the provider when adding the method to a cart | POST | /store/carts/:id/shipping-methods | hook-enabled setup | Cart shipping method reflects hook data | 200 |
| E12 | 970 | leaves the price untouched when the hook returns nothing | POST | /store/shipping-options/:id/calculate | hook returns undefined | Price remains provider default | 200 |

Notes: Calculated options have `price_type: "calculated"` and require a separate `POST /store/shipping-options/:id/calculate` call to obtain the amount. The test provider returns `1.5 * item_quantity * currency_rate`. Cart currency flows through both calculate and add paths. Multi-profile carts scope each option's pricing to items from its own shipping profile / location. Promotion adjustments recompute when the shipping price changes.

## Cluster F - Storefront shipping option translations (3 declarations)

Spec: `shipping-option/store/shipping-option-translation.spec.ts` (3 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| F1 | 219 | should return translated shipping options when cart has locale | POST /store/carts (locale: "fr-FR") then GET /store/shipping-options | /store/shipping-options?cart_id=... | - | `{ shipping_options: [{ id, name: "Option d'expedition test" }] }` | 200 |
| F2 | 255 | should return translated shipping options when locale is changed | POST /store/carts (fr-FR), GET, POST /store/carts/:id (de-DE), GET | /store/shipping-options?cart_id=... | - | French `name: "Option d'expedition test"`; German `name: "Test-Versandoption"` | 200 |
| F3 | 306 | should return original shipping option name when no translation exists | POST /store/carts (locale: "ja-JP") then GET | /store/shipping-options?cart_id=... | - | `{ shipping_options: [{ id, name: "Test shipping option" }] }` (original) | 200 |

Notes: Translation module seeded via `/admin/translations/batch` with `{ create: [{ reference_id, reference: "shipping_option", locale_code, translations: { name } }] }`. Store resolves locale from cart, falls back to original name when no translation exists for that locale.

## Cluster G - Shipping option types (4 declarations)

Spec: `shipping-option-type/admin/shipping-option-type.spec.ts` (4 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| G1 | 47 | returns a list of shipping option types | GET | /admin/shipping-option-types | - | `{ shipping_option_types: [{ id: /sotype_.{24}/, label, code, description, created_at, updated_at }] }` | 200 |
| G2 | 73 | returns a list of shipping option types matching free text search param | GET | /admin/shipping-option-types?q=st1 | - | `[{ label: "Test1", code: "test1", ... }]` | 200 |
| G3 | 93 | returns a list of shipping option types matching code search param | GET | /admin/shipping-option-types?code=test1 | - | `[{ label: "Test1", code: "test1", ... }]` | 200 |
| G4 | 115 | returns a shipping option type | GET | /admin/shipping-option-types/:id | - | `{ shipping_option_type: { id, label, code, description, created_at, updated_at } }` | 200 |

Notes: ID prefix is `sotype_` plus 24 chars. List supports `q` (free text), `code`, `label`, `description` filters. Create accepts `{ label, code, description? }` (strict). Update accepts any subset. Delete returns `{ id, object: "shipping_option_type", deleted: true }`.

## Cluster H - Shipping profiles lifecycle (1 declaration)

Spec: `shipping-profile/admin/shipping-profile.spec.ts` (1 active).

| # | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|
| H1 | 19 | should test the entire lifecycle of a shipping profile | POST / GET / GET / POST / DELETE / GET | /admin/shipping-profiles, /admin/shipping-profiles/:id | Create `{ name: "test-profile-2023", type: "custom" }`; Update `{ name: "test-profile-updated", type: "express", metadata: { my_new_key: "my_new_value" } }` | Create `{ shipping_profile: { id, created_at, updated_at, name, type } }`; List returns 1 item; Retrieve returns same id; Update returns updated name/type/metadata; Delete `{ id, object: "shipping_profile", deleted: true }`; Get after delete 404 | 200/200/200/200/200/404 |

Notes: Single `it` block covers full CRUD. Create requires `name` and `type`. Update accepts `name`, `type`, `metadata`. List supports `q`, `id`, `type`, `name` filters.

## Response-shape notes

- **Fulfillment set**: `{ id, name, type, service_zones: [{ id, name, fulfillment_set_id, geo_zones: [{ id, country_code, type, province_code?, city?, postal_expression? }], metadata, created_at, updated_at, deleted_at }] }`.
- **Service zone deletion**: `{ id, object: "service_zone", deleted: true, parent: { id, ...fulfillment_set } }`.
- **Fulfillment provider list**: `{ fulfillment_providers: [{ id, is_enabled }], count, offset, limit }`. ID format is `manual_<provider-id>` or `manual-calculated_<provider-id>-calculated`.
- **Stock location**: `{ id, name, address: { id, address_1, address_2?, country_code, city?, province?, postal_code?, phone?, company?, metadata? }, metadata?, sales_channels?, fulfillment_sets?, fulfillment_providers? }`.
- **Shipping option (admin retrieve)**: `{ id, name, price_type, provider_id, provider: {id, is_enabled}, service_zone_id, service_zone: {...}, shipping_profile_id, shipping_profile: {...}, type: {id, label, description, code, ...}, data, metadata, prices: [{ id, amount, currency_code, max_quantity, min_quantity, price_list, price_list_id, price_set_id, raw_amount: {precision, value}, rules_count, title, created_at, updated_at, deleted_at, price_rules: [{attribute, operator, value}] }], rules: [{ id, operator, attribute, value }] }`.
- **Shipping option (store list)**: `{ id, name, price_type, amount?, provider_id, calculated_price?: { calculated_amount, is_calculated_price_tax_inclusive }, is_tax_inclusive?, insufficient_inventory? }`. Calculated options omit `amount` and `calculated_price` until `/calculate` is called.
- **Shipping option type**: `{ id: /sotype_.{24}/, label, code, description, created_at, updated_at }`.
- **Shipping profile**: `{ id, name, type, metadata?, created_at, updated_at, deleted_at? }`.
- **Shipping option rule batch**: `{ created: [{id, operator, attribute, value, shipping_option_id}], updated: [...], deleted: [...] }`.
- **Delete envelopes**: `{ id, object: "<entity>", deleted: true }` for fulfillment_set, service_zone (plus `parent`), stock_location, shipping_option, shipping_option_type, shipping_profile.
- **Error envelopes**: `{ type: "invalid_data"|"not_found", message }`. 400 for validation, 404 for missing entity, 403 for RBAC denial.

## Route-handler sources

- `/tmp/medusa-ref/packages/medusa/src/api/admin/fulfillment-sets/[id]/route.ts` (DELETE), `[id]/service-zones/route.ts` (POST), `[id]/service-zones/[zone_id]/route.ts` (GET/POST/DELETE).
- `/tmp/medusa-ref/packages/medusa/src/api/admin/fulfillment-providers/route.ts` (GET) and `validators.ts`.
- `/tmp/medusa-ref/packages/medusa/src/api/admin/stock-locations/route.ts` (POST/GET), `[id]/route.ts` (GET/POST/DELETE), `[id]/fulfillment-providers/route.ts`, `[id]/fulfillment-sets/route.ts`, `[id]/sales-channels/route.ts`, and `validators.ts`.
- `/tmp/medusa-ref/packages/medusa/src/api/admin/shipping-options/route.ts` (GET/POST), `[id]/route.ts` (GET/POST/DELETE), `[id]/rules/batch/route.ts`, and `validators.ts`.
- `/tmp/medusa-ref/packages/medusa/src/api/admin/shipping-option-types/route.ts` (GET/POST), `[id]/route.ts` (GET/POST/DELETE), and `validators.ts`.
- `/tmp/medusa-ref/packages/medusa/src/api/admin/shipping-profiles/route.ts` (POST/GET), `[id]/route.ts` (GET/POST/DELETE), and `validators.ts`.
- `/tmp/medusa-ref/packages/medusa/src/api/store/shipping-options/route.ts` (GET), `[id]/calculate/route.ts` (POST), and `validators.ts`.
