# P14 Shipping - Native State Audit

Lane scope: fulfillment sets, providers, stock locations, shipping options and profiles.
Upstream specs: 11 files, ~73 declarations across fulfillment/admin, stock-location/admin,
shipping-option/admin, shipping-option/store, shipping-option-type/admin, shipping-profile/admin.

## Existing shop SQL functions (do not duplicate)

### Fulfillment sets and service zones (18_sets.sql)
- `shop.shipping_external_id(t, internal_id)` - external ID strip
- `shop.shipping_set_id(t, external_id)` - validated internal ID
- `shop.shipping_set_check_object(body, allowed)` - body key validator
- `shop.shipping_set_label(body)` - name extractor
- `shop.shipping_set_country(body, key)` - country code extractor
- `shop.shipping_zone_document(t, z)` - zone JSON builder
- `shop.shipping_set_document(t, s)` - fulfillment set JSON builder
- `shop.shipping_warehouse_document(t, s)` - warehouse compatibility JSON
- `shop.shipping_set_fields(query)` - field projection parser
- `shop.shipping_set_project(doc, fields)` - field projection applicator
- `shop.shipping_set_current_fields()` - request-scoped fields
- `shop.shipping_set_response(t, s, fields)` - warehouse vs set response
- `shop.api_get_fulfillment_sets(...)` - list sets
- `shop.api_get_fulfillment_sets_one(...)` - get one set
- `shop.shipping_set_write(t, rid, body, creating)` - create/update set
- `shop.api_post_fulfillment_sets(...)` - create set
- `shop.api_post_fulfillment_sets_one(...)` - update set
- `shop.shipping_zone_parent(t, rid)` - lock parent set
- `shop.shipping_zone_response(t, z, fields)` - zone response
- `shop.api_get_fulfillment_sets_id_service_zones_zone(...)` - get zone
- `shop.shipping_zone_cover(t, zone_id, coverage, creating)` - geo zone writer
- `shop.shipping_zone_write(t, rid, sub_id, body, creating)` - zone create/update
- `shop.api_zone_add(...)` - create zone
- `shop.api_zone_edit(...)` - update zone
- `shop.shipping_zone_remove(t, who, zone_id)` - cascade zone delete
- `shop.api_zone_drop(...)` - delete zone
- `shop.api_delete_fulfillment_sets_one(...)` - delete set

### Shipping options and rules (19_options.sql)
- `shop.shipping_option_external(t, internal_id)` - external ID strip
- `shop.shipping_option_keys(doc, allowed)` - body key validator
- `shop.shipping_option_item_id(doc, member)` - ID format check
- `shop.shipping_option_lock(t, rid, batch)` - row lock
- `shop.shipping_option_rule_document(t, r)` - rule JSON builder
- `shop.shipping_option_document(t, o, fields)` - option JSON builder
- `shop.shipping_option_filter(value)` - array/scalar filter
- `shop.shipping_option_date_match(instant, bounds)` - date range filter
- `shop.shipping_option_query(body, listing)` - query validator
- `shop.api_get_shipping_options(...)` - list options
- `shop.api_get_shipping_options_one(...)` - get one option
- `shop.shipping_option_legacy_support(t)` - legacy zone bootstrap
- `shop.shipping_option_priced(t, price_set, lane, creating)` - price writer
- `shop.shipping_option_rules(t, oid, lane, creating)` - rule writer
- `shop.shipping_option_write(t, who, rid, body, creating)` - option create/update
- `shop.api_post_shipping_options(...)` - create option
- `shop.api_post_shipping_options_one(...)` - update option
- `shop.api_delete_shipping_options_one(...)` - delete option
- `shop.shipping_batch_condition(item, revising)` - rule condition validator
- `shop.api_shippingrules_batch(...)` - batch rule create/update/delete

### Shipping profiles and option types (10_profiles.sql)
- `shop.shipping_registry_tenant(row_id)` - tenant from ID
- `shop.shipping_registry_id(t, row_id)` - external ID from internal
- `shop.shipping_profile_name_prefix(t)` - tenant-scoped name prefix
- `shop.shipping_profile_document(t, profile)` - profile JSON builder
- `shop.shipping_type_document(t, option_type)` - option type JSON builder
- `shop.api_profiles_list(...)` - list profiles
- `shop.api_profiles_get(...)` - get one profile
- `shop.shipping_profile_write(t, rid, body, creating)` - profile create/update
- `shop.api_profiles_create(...)` - create profile
- `shop.api_post_shipping_profiles_one(...)` - update profile
- `shop.api_delete_shipping_profiles_one(...)` - delete profile
- `shop.api_get_shipping_option_types(...)` - list option types
- `shop.api_get_shipping_option_types_one(...)` - get one option type
- `shop.shipping_type_write(t, rid, body, creating)` - type create/update
- `shop.api_post_shipping_option_types(...)` - create type
- `shop.api_post_shipping_option_types_one(...)` - update type
- `shop.api_delete_shipping_option_types_one(...)` - delete type

### Stock locations (catalog/locations.sql)
- `shop.catalog_location_key(t, rid)` - location ID resolver
- `shop.catalog_location_lock(t, rid)` - row lock
- `shop.catalog_location_channels(t, site_id)` - channel list
- `shop.catalog_location_document(l)` - location JSON builder
- `shop.catalog_location_providers(site_id)` - provider list
- `shop.catalog_location_graph(t, l)` - full location document
- `shop.api_locations_get(...)` - get one location
- `shop.api_locations_list(...)` - list locations
- `shop.catalog_location_address(a)` - address validator
- `shop.catalog_location_save(t, rid, body)` - location create/update
- `shop.api_locations_create(...)` - create location
- `shop.api_post_stock_locations_one(...)` - update location
- `shop.api_delete_stock_locations_one(...)` - delete location
- `shop.catalog_location_delta(body)` - add/remove batch parser
- `shop.api_fulfillmentcfg_location_providers(...)` - link providers
- `shop.api_fulfillmentcfg_location_channels(...)` - link channels
- `shop.api_fulfillmentcfg_location_sets(...)` - create fulfillment set

### Fulfillment providers (11_layouts.sql)
- `shop.api_fulfillmentcfg_providers(...)` - list providers
- `shop.api_fulfillmentcfg_provider_options(...)` - list provider options

### Store delivery (67_delivery.sql)
- `shop.delivery_options(held, details, subtotal, area, selected)` - store option list
- `shop.options_list(t, who, rid, body)` - store GET /store/shipping-options
- `shop.calculate(t, who, rid, body)` - store POST /store/shipping-options/:id/calculate

## Existing Blood verification functions

### native/admin/shipping/sets.blood
- `shipping_sets()` - fulfillment set CRUD, service zone CRUD, geo zone editing, tenant isolation, field projection, warehouse compatibility envelope

### native/admin/shipping/options.blood
- `shipping_options()` - legacy and modern option CRUD, rule batch, price editing, field projection, zone/location filtering, time bounds, tombstone visibility, cross-tenant isolation

### native/admin/shipping/profiles.blood
- `shipping_profiles()` - profile CRUD, tenant isolation, metadata clearing, list pagination
- `shipping_profiles_types()` - option type CRUD, filtering, search, pagination

### native/admin/catalog/locations.blood
- `catalog_locations_study()` - stock location CRUD, provider/channel/set linking, address updates, field projection, tenant isolation

### storefront/configuration/fulfillmentcfg.blood
- `fulfillmentcfg()` - fulfillment provider listing, filtering, options, location linking/unlinking, replay, tenant isolation, input validation

### storefront/configuration/shippingrules.blood
- `shippingrules()` - rule batch create/update/delete, replay, conflict detection, cross-option isolation, capacity limits

### storefront/checks/shipping_scope.blood
- `shipping_scope()` - cross-tenant shipping option isolation, field projection

## Per-capability coverage

### Fulfillment set CRUD (5 declarations in fulfillment-sets.spec.ts)
- **COVERED**: `shop.api_post_fulfillment_sets`, `shop.api_delete_fulfillment_sets_one`, `shop.api_zone_add`, `shop.api_zone_edit`, `shop.api_zone_drop` in `18_sets.sql`. Tested by `shipping_sets()` in `sets.blood`.
- Response fields: id, name, type, service_zones (with geo_zones), created_at, updated_at
- Rejects: anonymous 401, shopper 403, invalid type 400, unknown parent 404, cross-tenant 404
- Medusa difference: Medusa creates fulfillment sets through the module service directly (not HTTP). Native supports HTTP creation.

### Fulfillment set RBAC (2 declarations in fulfillment-sets-rbac.spec.ts)
- **MISSING**: Medusa tests fine-grained RBAC roles (fulfillment_set:create vs fulfillment_set:update) for service zone operations. Native uses a single admin flag; all staff have equal access.
- No RBAC module exists in the native implementation.

### Fulfillment provider listing (2 declarations in fulfillment-provider.spec.ts)
- **COVERED**: `shop.api_fulfillmentcfg_providers` in `11_layouts.sql` with `stock_location_id` filtering. Tested by `fulfillmentcfg()` in `fulfillmentcfg.blood`.
- Response fields: id, name, is_enabled, created_at
- Rejects: shopper 403, invalid provider ID 400, unknown provider 404
- Medusa difference: Medusa registers test providers (manual_test-provider, manual-calculated_test-provider-calculated). Native registers only `manual_manual`.

### Stock location CRUD and linking (18 declarations in stock-location.spec.ts)
- **COVERED**: `shop.api_locations_list`, `shop.api_locations_get`, `shop.api_locations_create`, `shop.api_post_stock_locations_one`, `shop.api_delete_stock_locations_one`, `shop.api_fulfillmentcfg_location_providers`, `shop.api_fulfillmentcfg_location_sets`, `shop.api_fulfillmentcfg_location_channels` in `catalog/locations.sql`. Tested by `catalog_locations_study()` in `locations.blood` and `fulfillmentcfg()` in `fulfillmentcfg.blood`.
- Response fields: id, name, country, address, metadata, fulfillment_providers, fulfillment_sets, sales_channels
- Rejects: anonymous 401, shopper 403, invalid input 400, cross-tenant 404, conflict 409
- Medusa difference: Native address handling merges updates into existing address rows. Medusa creates new address records.

### Stock location fulfillment provider linking (2 declarations in stock-location/fulfillment-provider.spec.ts)
- **COVERED**: `shop.api_fulfillmentcfg_location_providers` in `catalog/locations.sql`. Tested by `fulfillmentcfg()` in `fulfillmentcfg.blood`.
- Response fields: stock_location with fulfillment_providers array
- Rejects: unknown provider 404, invalid ID 400, empty batch 400

### Shipping option CRUD (20 declarations in shipping-option/admin/shipping-option.spec.ts)
- **COVERED**: `shop.api_get_shipping_options`, `shop.api_get_shipping_options_one`, `shop.api_post_shipping_options`, `shop.api_post_shipping_options_one`, `shop.api_delete_shipping_options_one` in `19_options.sql`. Tested by `shipping_options()` in `options.blood`.
- Response fields: id, name, price_type, prices (with price_rules), provider, service_zone, shipping_profile, type, rules, metadata, data
- Rejects: missing required fields 400, invalid provider 400, both type and type_id 400, cross-tenant 404
- Medusa difference: Native supports legacy 5-field format and modern format. Price rules on prices only accept `item_total` attribute.

### Store shipping options (4 declarations in shipping-option/store/shipping-option.spec.ts)
- **COVERED**: `shop.options_list` in `67_delivery.sql`. Tested by storefront verify suite.
- Response fields: id, name, provider_id, amount, price_type, calculated_price, insufficient_inventory
- Rejects: missing cart_id 400, unknown cart 404
- Medusa difference: Native returns a fallback ground option when no options match. Medusa returns empty list.

### Store shipping option calculated (12 declarations in shipping-option-calculated.spec.ts)
- **PARTIAL**: `shop.calculate` and `shop.delivery_options` in `67_delivery.sql` handle basic calculated pricing.
- Covered: flat and calculated option listing, basic price calculation, currency matching
- Missing: per-location item pricing breakdown (Medusa tests that each option prices from its own location's items), provider hook forwarding, promotion adjustment recomputation after shipping price changes
- Medusa difference: Native calculates from total cart items matching the shipping profile. Medusa calculates from each location's specific items.

### Store shipping option translation (3 declarations in shipping-option-translation.spec.ts)
- **PARTIAL**: `shop.options_list` calls `shop.cart_translation` for shipping option names.
- Covered: basic translation lookup when cart has locale
- Missing: verification of fallback to original name when no translation exists (needs testing)
- Medusa difference: Native uses a simple translation table. Medusa uses a translation module.

### Shipping option type CRUD (4 declarations in shipping-option-type/admin/shipping-option-type.spec.ts)
- **COVERED**: `shop.api_get_shipping_option_types`, `shop.api_get_shipping_option_types_one`, `shop.api_post_shipping_option_types`, `shop.api_post_shipping_option_types_one`, `shop.api_delete_shipping_option_types_one` in `10_profiles.sql`. Tested by `shipping_profiles_types()` in `profiles.blood`.
- Response fields: id, label, code, description, created_at, updated_at
- Rejects: missing required fields 400, cross-tenant 404, invalid query 400

### Shipping profile lifecycle (1 declaration in shipping-profile/admin/shipping-profile.spec.ts)
- **COVERED**: `shop.api_profiles_list`, `shop.api_profiles_get`, `shop.api_profiles_create`, `shop.api_post_shipping_profiles_one`, `shop.api_delete_shipping_profiles_one` in `10_profiles.sql`. Tested by `shipping_profiles()` in `profiles.blood`.
- Response fields: id, name, type, metadata, created_at, updated_at
- Rejects: missing required fields 400, duplicate name 409, cross-tenant 404

## Summary

**COVERED (routes implemented with tests):**
- Fulfillment set CRUD and service zone management (5 declarations)
- Fulfillment provider listing with location filtering (2 declarations)
- Stock location CRUD and linking (18 + 2 = 20 declarations)
- Shipping option CRUD with rules and prices (20 declarations)
- Shipping option type CRUD (4 declarations)
- Shipping profile CRUD (1 declaration)
- Store shipping option listing (4 declarations)

**PARTIAL (basic implementation exists, advanced features missing):**
- Store calculated shipping options (12 declarations): basic pricing works, per-location breakdown and hook forwarding missing
- Store shipping option translation (3 declarations): basic translation exists, fallback behavior unverified

**MISSING (not implemented):**
- Fulfillment set RBAC (2 declarations): no fine-grained role-based access control

**Total: ~73 declarations**
- Covered: ~54 (fulfillment sets, providers, locations, shipping options, types, profiles, store listing)
- Partial: ~15 (calculated pricing, translation)
- Missing: ~2 (RBAC)
- Other: ~2 (unaccounted)

## Five concrete absent behaviors

1. **Fulfillment set RBAC**: Medusa tests that users with `fulfillment_set:update` can add service zones but users with only `fulfillment_set:create` cannot. Native has no RBAC module; all admin users have equal access.

2. **Calculated shipping per-location item pricing**: Medusa tests that each calculated option prices from only its own location's items. Native calculates from all cart items matching the shipping profile, not per-location.

3. **Provider hook forwarding for calculated options**: Medusa tests that hooks can modify calculated prices before they reach the client. Native has no hook mechanism for calculated pricing.

4. **Promotion adjustment recomputation after shipping price change**: Medusa tests that cart promotions are recomputed when shipping prices change due to item updates. Native does not adjust promotions when shipping costs change.

5. **Shipping option translation fallback verification**: While `shop.cart_translation` is called, the specific behavior of returning the original name when no translation exists has not been verified against the Medusa spec's expectations.
