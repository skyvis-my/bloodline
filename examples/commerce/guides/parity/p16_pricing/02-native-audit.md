# P16 Pricing: Native Audit

Lane scope: price lists, price preferences, currencies, tax regions, sales channels.
Upstream specs: price-list/admin/price-list.spec.ts (18), price-list/admin/rbac.spec.ts (4), price-preference/admin/price-preference.spec.ts (8), currency/admin/currency.spec.ts (3), tax-region/admin/tax-region.spec.ts (5), sales-channel/admin/sales-channel.spec.ts (15). Total: 53 declarations.

## Price Lists (22 declarations: 18 functional + 4 RBAC)

### COVERED

**POST /admin/price-lists** (create)
- File: `native/admin/pricing/lists.sql` line 430 (`shop.api_pricelists_create`)
- Test: `native/admin/pricing/lists.blood` line 7 (`pricing_lists_study`)
- Supports both catalog-style (name/currency/prices) and Medusa-style (title/type/status/starts_at/ends_at/rules/prices/metadata) creation
- Returns `pricelist` key for catalog, `price_list` key for Medusa-style
- Validates field types, date formats, price limits (64 max), audience rules
- Rejects duplicates (409), bad input (400), shopper access (403)

**GET /admin/price-lists/:id** (get by id)
- File: `native/admin/pricing/lists.sql` line 526 (`shop.api_pricelists_get`)
- Test: `native/admin/pricing/lists.blood` line 10, 27
- Supports `fields` query parameter for projection
- Returns correct key based on catalog vs Medusa style

**GET /admin/price-lists** (list)
- File: `native/admin/pricing/lists.sql` line 541 (`shop.api_pricelists_list`)
- Test: `native/admin/pricing/lists.blood` line 30
- Supports: `q` (search by title/description), `id[]`, `status[]`, `order`, `limit`, `offset`, `fields`
- Returns `price_lists`, `count`, `limit`, `offset`

**POST /admin/price-lists/:id** (update)
- File: `native/admin/pricing/lists.sql` line 657 (`shop.api_pricebatch_update`)
- Test: `native/admin/pricing/lists.blood` line 12, 49
- Supports: title, description, status, type, starts_at, ends_at, rules, metadata
- Metadata merge with empty-string removal
- Tenant isolation: second-admin gets 404

**POST /admin/price-lists/:id/prices/batch** (batch price operations)
- File: `native/admin/pricing/lists.sql` line 907 (`shop.api_pricebatch_prices_batch`)
- Test: `native/admin/pricing/lists.blood` line 15, 34, 61
- Supports create/update/delete in single request
- Upsert behavior on create (overlapping tier replaces existing)
- Returns created, updated, deleted arrays

**DELETE /admin/price-lists/:id** (delete)
- File: `native/admin/pricing/lists.sql` line 740 (`shop.api_pricebatch_delete`)
- Test: `native/admin/pricing/lists.blood` line 23, 71
- Soft-deletes price list, prices, price rules
- Returns `{id, object: "price_list", deleted: true}`

**POST /admin/price-lists/:id/products** (remove products from list)
- File: `native/admin/pricing/lists.sql` line 912 (`shop.api_pricebatch_products`)
- Test: `native/admin/pricing/lists.blood` line 17, 65
- Accepts `{remove: [...]}` array of product IDs

**GET /admin/price-lists/:id/prices** (list prices)
- File: `native/admin/pricing/lists.sql` line 607 (`shop.api_get_price_lists_id_prices`)
- Test: `native/admin/pricing/lists.blood` line 20, 40, 66
- Supports: `fields`, `order`, `limit`, `offset`
- Returns prices with `price_set.variant.id`, `price_rules`, `rules`

**Tenant isolation and auth**
- Test: `native/admin/pricing/lists.blood` lines 6, 10, 48, 64
- Shopper (alice) gets 403 on writes
- Cross-tenant (second-admin) gets 404 on all operations

**Customer group rules**
- File: `native/admin/pricing/lists.sql` line 269 (`shop.pricing_lists_audience`)
- Validates group IDs exist and belong to tenant

**Region rules on prices**
- File: `native/admin/pricing/lists.sql` line 380 (in `shop.pricing_lists_insert`)
- Validates region exists for the tenant

### PARTIAL

**RBAC (4 declarations)**
- Medusa tests fine-grained RBAC roles: price_list:create, price:create, price:update, price:delete
- Native uses a single admin flag for all operations
- This is a known architectural choice documented in COVERAGE.md: "Staff authorization still uses the application admin flag"
- Status: PARTIAL - the operations work but lack granular role separation

### MISSING vs Medusa

1. **`includes_tax` on price lists** - Medusa spec has this commented out as TODO. Not implemented in native.
2. **Cascade on variant delete** - Medusa tests that deleting a variant removes its prices from price lists. Native relies on the JOIN in `pricing_lists_tiers` to filter out orphaned prices (line 122-127 of lists.sql), so they become invisible but are not physically deleted.
3. **Exact Medusa error messages** - Native returns status codes without Medusa-style error message strings (e.g., "Price list with id: X was not found").

## Price Preferences (8 declarations)

### COVERED

**POST /admin/price-preferences** (create)
- File: `native/admin/pricing/rates.sql` line 298 (`shop.api_post_price_preferences`)
- Test: `native/admin/pricing/rates.blood` line 55 (`pricing_rates_preferences_study`)
- Supports both standard (attribute/value/is_tax_inclusive) and legacy (name/currency/pricelist_id/tax_included) formats
- Default is_tax_inclusive: false

**GET /admin/price-preferences** (list)
- File: `native/admin/pricing/rates.sql` line 162 (`shop.api_get_price_preferences`)
- Test: `native/admin/pricing/rates.blood` line 79
- Supports: id, attribute, value, limit, offset filtering
- Pagination with count

**GET /admin/price-preferences/:id** (get by id)
- File: `native/admin/pricing/rates.sql` line 202 (`shop.api_get_price_preferences_one`)
- Test: `native/admin/pricing/rates.blood` line 74

**POST /admin/price-preferences/:id** (update)
- File: `native/admin/pricing/rates.sql` line 303 (`shop.api_post_price_preferences_one`)
- Test: `native/admin/pricing/rates.blood` line 73
- Partial update: can change just is_tax_inclusive without touching attribute/value

**DELETE /admin/price-preferences/:id** (delete)
- File: `native/admin/pricing/rates.sql` line 308 (`shop.api_delete_price_preferences_one`)
- Test: `native/admin/pricing/rates.blood` line 88
- Returns `{id, object: "price_preference", deleted: true}`

**Tax inclusive checkout integration**
- File: `native/admin/pricing/rates.blood` line 122 (`pricing_inclusive_checkout`)
- Tests full lifecycle: create preference, create cart, add items, quote, toggle preference, verify re-quote, complete order

**Tenant isolation**
- Test: `native/admin/pricing/rates.blood` lines 63-69
- Cross-tenant gets 404, shopper gets 403

## Currencies (3 declarations)

### COVERED

**GET /admin/currencies** (list)
- File: `native/admin/pricing/locales.sql` line 422 (`shop.api_get_currencies`)
- Implementation: `shop.pricing_locales_catalog` at line 308
- 128-entry searchable catalog (documented in COVERAGE.md)
- Supports: `q` (search by name/code), `order`, `limit`, `offset`

**GET /admin/currencies/:id** (get by id)
- File: `native/admin/pricing/locales.sql` line 427 (`shop.api_get_currencies_id`)

**Store currency routes**
- GET /store/currencies and GET /store/currencies/:id registered in operations.blood lines 1162-1164

### MISSING vs Medusa

1. No explicit test in the native Blood suite verifies the 128-entry count or specific currency names (awg, gmd, htg, usd) as Medusa's spec does. The catalog is seeded in migration SQL.

## Tax Regions (5 declarations)

### COVERED

**POST /admin/tax-regions** (create)
- File: `native/admin/pricing/zones.sql` line 116 (`shop.api_zones_create`)
- Test: `native/admin/pricing/zones.blood` line 66 (`pricing_zones_study`)
- Supports country-level (requires provider_id) and province-level (requires parent_id)
- Also supports legacy "priced" zone format with country/currency/rate

**GET /admin/tax-regions** (list)
- File: `native/admin/pricing/zones.sql` line 42 (`shop.api_zones_list`)
- Returns both `zones` and `tax_regions` keys (same data)
- Excludes rate_country kind entries

**GET /admin/tax-regions/:id** (get by id)
- File: `native/admin/pricing/zones.sql` line 55 (`shop.api_zones_get`)
- Returns children array, parent_id, provider_id, metadata

**POST /admin/tax-regions/:id** (update)
- File: `native/admin/pricing/zones.sql` line 172 (`shop.api_post_tax_regions_id`)
- Test: `native/admin/pricing/zones.blood` line 102
- Supports: province_code, provider_id, metadata updates
- Also supports legacy "priced" zone updates

**DELETE /admin/tax-regions/:id** (delete)
- File: `native/admin/pricing/zones.sql` line 221 (`shop.api_taxrules_delete_tax_regions_id`)
- Test: `native/admin/pricing/zones.blood` line 121
- Cascades to children (verified by checking child returns 404 after parent delete)

**Tax providers**
- File: `native/admin/pricing/zones.sql` line 307 (`shop.api_featureinfo_tax_providers`)
- Test: `native/admin/pricing/zones.blood` line 75
- GET /admin/tax-providers with id, is_enabled, limit, offset filtering

**Tax rates CRUD**
- File: `native/admin/pricing/rates.sql` lines 36-143
- Test: `native/admin/pricing/rates.blood` line 3 (`pricing_rates_study`)
- POST/GET/DELETE /admin/tax-rates and /admin/tax-rates/:id

**Tax rate rules**
- File: `native/admin/pricing/zones.sql` lines 246, 285
- POST /admin/tax-rates/:id/rules (create)
- DELETE /admin/tax-rates/:id/rules/:id (delete)

**Province-level tax checkout**
- Test: `native/admin/pricing/zones.blood` line 17 (`pricing_province_checkout`)
- Full lifecycle: create country/province regions, set rates, checkout with province-specific tax

**Tenant isolation**
- Test: `native/admin/pricing/zones.blood` lines 70-73, 93-96, 119-120

### MISSING vs Medusa

1. **Country without provider error message** - Medusa returns explicit "Provider is required when creating a non-province tax region" message. Native returns 400 status without the specific message string.
2. **updateTaxRegionsWorkflow empty input** - Medusa tests that the workflow with empty input does not call listTaxRegions. Native has no workflow engine equivalent.

## Sales Channels (15 declarations)

### COVERED

**POST /admin/sales-channels** (create)
- File: `native/admin/catalog/channels.sql` line 155 (`shop.api_channels_create`)
- Test: `native/admin/catalog/channels.blood` line 3 (`catalog_channels_study`)
- Supports: id, name, description, kind, currency, is_disabled
- Revived channels clear former links

**GET /admin/sales-channels** (list)
- File: `native/admin/catalog/channels.sql` line 80 (`shop.api_channels_list`)
- Supports: name, q (search by name/description), is_disabled, publishable_key_id, location_id, limit, offset

**GET /admin/sales-channels/:id** (get by id)
- File: `native/admin/catalog/channels.sql` line 70 (`shop.api_channels_get`)
- Supports fields=id,deleted_at and fields=*stock_locations expansion

**POST /admin/sales-channels/:id** (update)
- File: `native/admin/catalog/channels.sql` line 181 (`shop.api_post_sales_channels_one`)
- Test: `native/admin/catalog/channels.blood` line 25
- Supports: name, description, is_disabled, kind, currency, metadata

**DELETE /admin/sales-channels/:id** (delete)
- File: `native/admin/catalog/channels.sql` line 200 (`shop.api_delete_sales_channels_one`)
- Test: `native/admin/catalog/channels.blood` line 46
- Cascades: product links, stock location links, default channel reference, publishable key links

**POST /admin/sales-channels/:id/products** (manage product membership)
- File: `native/admin/catalog/channels.sql` line 258 (`shop.api_post_sales_channels_one_products`)
- Test: `native/admin/catalog/channels.blood` line 33
- Supports: products (replacement), add/remove

**GET /admin/sales-channels/:id/products** (list products)
- File: `native/admin/catalog/channels.sql` line 223 (`shop.api_get_sales_channels_one_products`)

**Tenant isolation**
- Test: `native/admin/catalog/channels.blood` lines 9-10, 16, 23, 33, 37, 45

**Publishable key integration**
- File: `native/admin/catalog/channels.sql` line 17 (`shop.catalog_channel_matches_key`)
- List filtering by publishable_key_id

**Stock location linkage**
- File: `native/admin/catalog/channels.sql` line 58 (in `shop.catalog_channel_detail`)
- List filtering by location_id

### PARTIAL

**Default sales channel delete protection**
- Medusa test: sales-channel.spec.ts line 252 - refuses to delete a channel used as default
- Native behavior: `channels.sql` line 215 - silently clears `default_sales_channel_id` on the store instead of refusing
- Status: PARTIAL - different behavior from Medusa

## Existing shop SQL Functions (do not duplicate)

### Price Lists (lists.sql)
- shop.pricing_lists_row, shop.pricing_lists_stamp, shop.pricing_lists_instant
- shop.pricing_lists_num, shop.pricing_lists_page, shop.pricing_lists_catalog_prices
- shop.pricing_lists_tier_handle, shop.pricing_list_scale, shop.pricing_lists_tiers
- shop.pricing_lists_pick, shop.pricing_lists_project, shop.pricing_lists_tier_fields
- shop.pricing_lists_doc, shop.pricing_lists_anchor, shop.pricing_lists_catalog_item
- shop.pricing_lists_audience, shop.pricing_lists_tier_input, shop.pricing_lists_tier_key
- shop.pricing_lists_insert, shop.api_pricelists_create, shop.api_pricelists_get
- shop.api_pricelists_list, shop.api_get_price_lists_id_prices, shop.api_pricebatch_update
- shop.pricing_lists_retire_prices, shop.api_pricebatch_delete, shop.pricing_lists_batch
- shop.api_pricebatch_prices_batch, shop.api_pricebatch_products

### Price Preferences & Tax Rates (rates.sql)
- shop.pricing_rates_doc, shop.pricing_rates_region
- shop.api_get_tax_rates, shop.api_get_tax_rates_one
- shop.pricing_rates_save, shop.api_post_tax_rates, shop.api_post_tax_rates_one
- shop.api_delete_tax_rates_one
- shop.pricing_rates_preference_doc, shop.api_get_price_preferences
- shop.api_get_price_preferences_one, shop.pricing_rates_preference_value
- shop.pricing_rates_preference_save, shop.api_post_price_preferences
- shop.api_post_price_preferences_one, shop.api_delete_price_preferences_one

### Tax Regions & Rate Rules (zones.sql)
- shop.pricing_zones_leaf, shop.pricing_zones_doc, shop.api_zones_list
- shop.api_zones_get, shop.pricing_zones_priced, shop.api_zones_create
- shop.api_post_tax_regions_id, shop.api_taxrules_delete_tax_regions_id
- shop.pricing_zones_rate_doc, shop.api_taxrules_post_tax_rates_id_rules
- shop.api_taxrules_delete_tax_rates_id_rules_child, shop.api_featureinfo_tax_providers

### Sales Channels (channels.sql)
- shop.catalog_channel_doc, shop.catalog_channel_matches_key, shop.catalog_channel_detach_keys
- shop.catalog_channel_detail, shop.api_channels_get, shop.api_channels_list
- shop.catalog_channel_validate, shop.api_channels_create
- shop.api_post_sales_channels_one, shop.api_delete_sales_channels_one
- shop.api_get_sales_channels_one_products, shop.catalog_channel_product_ids
- shop.api_post_sales_channels_one_products

### Currencies (locales.sql)
- shop.pricing_locales_catalog, shop.api_get_currencies, shop.api_get_currencies_id

## Summary

The native implementation covers the vast majority of the 53 upstream declarations with working HTTP routes, SQL functions, Blood test assertions, tenant isolation, and auth denial. The main gaps are:

1. **Fine-grained RBAC on price list operations** - Medusa tests role-based separation (price_list:create vs price:create). Native uses a single admin flag.
2. **Default sales channel delete protection** - Medusa refuses; native silently clears the reference.
3. **Medusa-style error message strings** - Native returns status codes without matching Medusa error text.
4. **`includes_tax` field on price lists** - Commented out in Medusa spec (TODO), not implemented.
5. **Variant delete cascade on price list prices** - Native hides orphans via JOIN filter but does not physically delete them.
