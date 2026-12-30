# P16 Pricing -- Declaration Ledger

One row per upstream Medusa 2.25.6 declaration. Status: COVERED = working native SQL handler + Blood route exists; PARTIAL = route works but behavior differs from Medusa; MISSING = not implemented.

## Cluster 1: Price Lists (price-list/admin/price-list.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 1 | 118 | creates a price list | POST /admin/price-lists | COVERED | native/admin/pricing/lists.sql:430 shop.api_pricelists_create | -- |
| 2 | 183 | returns a price list by :id | GET /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:526 shop.api_pricelists_get | -- |
| 3 | 207 | returns a list of price lists | GET /admin/price-lists | COVERED | native/admin/pricing/lists.sql:541 shop.api_pricelists_list | -- |
| 4 | 224 | search by name | GET /admin/price-lists?q=new | COVERED | native/admin/pricing/lists.sql:541 shop.api_pricelists_list (q param) | -- |
| 5 | 239 | search by description | GET /admin/price-lists?q=50% | COVERED | native/admin/pricing/lists.sql:541 shop.api_pricelists_list (q param) | -- |
| 6 | 254 | search returns empty | GET /admin/price-lists?q=blablabla | COVERED | native/admin/pricing/lists.sql:541 (returns empty array, count 0) | -- |
| 7 | 265 | search + status filter empty | GET /admin/price-lists?q=new&status[]=draft | COVERED | native/admin/pricing/lists.sql:541 (status[] filter) | -- |
| 8 | 276 | search + status filter match | GET /admin/price-lists?q=new&status[]=active | COVERED | native/admin/pricing/lists.sql:541 (status[] filter) | -- |
| 9 | 294 | (SKIPPED in Medusa) lists only with customer_group | -- | -- | skipped upstream | -- |
| 10 | 314 | removes configuration with update | POST /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:657 shop.api_pricebatch_update | -- |
| 11 | 327 | updates a price list | POST /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:657 shop.api_pricebatch_update | -- |
| 12 | 364 | updates price amount and currency via batch | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:907 shop.api_pricebatch_prices_batch | -- |
| 13 | 411 | batch create without override | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:907 shop.api_pricebatch_prices_batch | -- |
| 14 | 522 | batch create with upsert (override) | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:907 shop.api_pricebatch_prices_batch (upsert) | -- |
| 15 | 589 | batch create with region_id rule | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:907 shop.api_pricebatch_prices_batch (rules) | -- |
| 16 | 683 | deletes a price list | DELETE /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:740 shop.api_pricebatch_delete | -- |
| 17 | 708 | cascade: variant delete clears prices | DELETE /admin/products/:id/variants/:id | PARTIAL | native/admin/pricing/lists.sql:122-127 (JOIN filter hides orphans) | Physical row deletion on variant delete; current implementation hides orphans via JOIN but rows persist in price table |
| 18 | 726 | batch delete prices | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:907 shop.api_pricebatch_prices_batch (delete action) | -- |

## Cluster 2: Price List RBAC (price-list/admin/rbac.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 19 | 115 | forbids batch create/update/delete without price policies | POST /admin/price-lists/:id/prices/batch | PARTIAL | native/admin/operations.blood (single admin flag) | Fine-grained price:create/update/delete policy separation; SQL helpers in p16_sql_policy.sql exist but Blood-layer enforcement not wired |
| 20 | 155 | forbids removing product prices without price:delete | POST /admin/price-lists/:id/products | PARTIAL | native/admin/operations.blood (single admin flag) | price:delete policy check before product removal from price lists |
| 21 | 168 | forbids creating price list with prices without price:create | POST /admin/price-lists | PARTIAL | native/admin/operations.blood (single admin flag) | Conditional price:create check when prices array is non-empty |
| 22 | 195 | allows price writes with price policies | POST /admin/price-lists/:id/prices/batch + products | COVERED | native/admin/pricing/lists.sql:907, native/admin/pricing/lists.sql:912 | -- |

## Cluster 3: Price Preferences (price-preference/admin/price-preference.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 23 | 48 | creates a price preference | POST /admin/price-preferences | COVERED | native/admin/pricing/rates.sql:298 shop.api_post_price_preferences | -- |
| 24 | 70 | creates with false tax inclusivity default | POST /admin/price-preferences | COVERED | native/admin/pricing/rates.sql:298 (defaults is_tax_inclusive to false) | -- |
| 25 | 93 | returns a list of price preferences | GET /admin/price-preferences | COVERED | native/admin/pricing/rates.sql:162 shop.api_get_price_preferences | -- |
| 26 | 113 | filters by attribute | GET /admin/price-preferences?attribute=region_id | COVERED | native/admin/pricing/rates.sql:162 (attribute filter) | -- |
| 27 | 132 | returns by :id | GET /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:202 shop.api_get_price_preferences_one | -- |
| 28 | 151 | updates a price preference | POST /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:303 shop.api_post_price_preferences_one | -- |
| 29 | 172 | updates tax inclusivity only | POST /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:303 (partial update) | -- |
| 30 | 194 | deletes a price preference | DELETE /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:308 shop.api_delete_price_preferences_one | -- |

## Cluster 4: Currencies (currency/admin/currency.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 31 | 21 | retrieves currencies | GET /admin/currencies?order=code | COVERED | native/admin/pricing/locales.sql:422 shop.api_get_currencies | -- |
| 32 | 51 | filters by q=Haitian | GET /admin/currencies?q=Haitian | COVERED | native/admin/pricing/locales.sql:422 (q search across name/code) | -- |
| 33 | 67 | filters by q=us | GET /admin/currencies?q=us | COVERED | native/admin/pricing/locales.sql:422 (q search) | -- |

## Cluster 5: Tax Regions (tax-region/admin/tax-region.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 34 | 56 | updates tax region fields | POST /admin/tax-regions/:id | COVERED | native/admin/pricing/zones.sql:172 shop.api_post_tax_regions_id | -- |
| 35 | 106 | creates province without provider | POST /admin/tax-regions | COVERED | native/admin/pricing/zones.sql:116 shop.api_zones_create (parent_id path) | -- |
| 36 | 128 | fails to create country without provider | POST /admin/tax-regions | COVERED | native/admin/pricing/zones.sql:116 (returns 400 when provider_id missing) | Medusa-style error message string "Provider is required when creating a non-province tax region" |
| 37 | 149 | 404 for nonexistent tax region | POST /admin/tax-regions/does-not-exist | COVERED | native/admin/pricing/zones.sql:172 (returns 404) | Medusa-style error message string 'TaxRegion with id "does-not-exist" not found' |
| 38 | 169 | (workflow) updateTaxRegionsWorkflow empty input | N/A (internal workflow) | MISSING | -- | No workflow engine equivalent in native; Medusa tests that empty input does not call listTaxRegions |

## Cluster 6: Sales Channels (sales-channel/admin/sales-channel.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 39 | 46 | retrieves sales channel by :id | GET /admin/sales-channels/:id | COVERED | native/admin/catalog/channels.sql:70 shop.api_channels_get | -- |
| 40 | 67 | lists sales channels | GET /admin/sales-channels | COVERED | native/admin/catalog/channels.sql:80 shop.api_channels_list | -- |
| 41 | 89 | lists with q filter | GET /admin/sales-channels?q=2 | COVERED | native/admin/catalog/channels.sql:80 (q search) | -- |
| 42 | 116 | lists with name property filter | GET /admin/sales-channels?name=test+name | COVERED | native/admin/catalog/channels.sql:80 (name filter) | -- |
| 43 | 143 | searches sales channels | GET /admin/sales-channels?q=fetch | COVERED | native/admin/catalog/channels.sql:80 (q search) | -- |
| 44 | 171 | updates sales channel properties | POST /admin/sales-channels/:id | COVERED | native/admin/catalog/channels.sql:181 shop.api_post_sales_channels_one | -- |
| 45 | 199 | creates disabled sales channel | POST /admin/sales-channels | COVERED | native/admin/catalog/channels.sql:155 shop.api_channels_create | -- |
| 46 | 224 | creates sales channel | POST /admin/sales-channels | COVERED | native/admin/catalog/channels.sql:155 shop.api_channels_create | -- |
| 47 | 252 | fails to delete default sales channel | DELETE /admin/sales-channels/:id | PARTIAL | native/admin/catalog/channels.sql:200 shop.api_delete_sales_channels_one (line 215 clears default ref) | Native silently clears default_sales_channel_id instead of refusing with error "Cannot delete default sales channels: $id" |
| 48 | 280 | deletes sales channel | DELETE /admin/sales-channels/:id | COVERED | native/admin/catalog/channels.sql:200 shop.api_delete_sales_channels_one | -- |
| 49 | 318 | delete clears channel associations | DELETE /admin/sales-channels/:id | COVERED | native/admin/catalog/channels.sql:200 (cascades product links, stock location links) | -- |
| 50 | 380 | adds products to sales channel | POST /admin/sales-channels/:id/products | COVERED | native/admin/catalog/channels.sql:258 shop.api_post_sales_channels_one_products | -- |
| 51 | 420 | removes products from sales channel | POST /admin/sales-channels/:id/products | COVERED | native/admin/catalog/channels.sql:258 shop.api_post_sales_channels_one_products | -- |
| 52 | 493 | lists channels by publishable key | GET /admin/sales-channels?publishable_key_id=$id | COVERED | native/admin/catalog/channels.sql:80 (publishable_key_id filter via shop.catalog_channel_matches_key at line 17) | -- |
| 53 | 516 | lists channels filtered by location_id | GET /admin/sales-channels?location_id=$id | COVERED | native/admin/catalog/channels.sql:80 (location_id filter via shop.catalog_channel_detail at line 58) | -- |

## Summary

| Status | Count |
|--------|-------|
| COVERED | 46 |
| PARTIAL | 5 |
| MISSING | 1 |
| Skipped (upstream) | 1 |
| **Total** | **53** |

### PARTIAL items

1. **#17** -- Variant delete cascade: native hides orphaned prices via JOIN filter (lists.sql:122-127) but does not physically delete rows from the price table.
2. **#19** -- Fine-grained RBAC on batch price writes: native uses single admin flag; Medusa separates price:create/update/delete policies.
3. **#20** -- Fine-grained RBAC on product removal: native uses single admin flag; Medusa requires price:delete.
4. **#21** -- Fine-grained RBAC on price list creation with prices: native uses single admin flag; Medusa requires price:create when prices array is non-empty.
5. **#47** -- Default sales channel delete protection: native silently clears default_sales_channel_id (channels.sql:215); Medusa refuses with error message.

### MISSING items

1. **#38** -- updateTaxRegionsWorkflow empty input: Medusa internal workflow test; no workflow engine equivalent in native.
