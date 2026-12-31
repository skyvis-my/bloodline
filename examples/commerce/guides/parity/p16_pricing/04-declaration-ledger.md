# P16 Pricing -- Declaration Ledger

One row per upstream Medusa 2.25.6 declaration. Status: COVERED = working native SQL handler + Blood route exists; PARTIAL = route works but behavior differs from Medusa; MISSING = not implemented.

## Cluster 1: Price Lists (price-list/admin/price-list.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 1 | 118 | creates a price list | POST /admin/price-lists | COVERED | native/admin/pricing/lists.sql:363 shop.api_pricelists_create | no executed proof (suite not listed in upstream/confirmed.txt) |
| 2 | 183 | returns a price list by :id | GET /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:474 shop.api_pricelists_get | no executed proof (suite not listed in upstream/confirmed.txt) |
| 3 | 207 | returns a list of price lists | GET /admin/price-lists | COVERED | native/admin/pricing/lists.sql:489 shop.api_pricelists_list | no executed proof (suite not listed in upstream/confirmed.txt) |
| 4 | 224 | search by name | GET /admin/price-lists?q=new | COVERED | native/admin/pricing/lists.sql:489 shop.api_pricelists_list (q read at :512) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 5 | 239 | search by description | GET /admin/price-lists?q=50% | COVERED | native/admin/pricing/lists.sql:489 shop.api_pricelists_list (q read at :512) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 6 | 254 | search returns empty | GET /admin/price-lists?q=blablabla | COVERED | native/admin/pricing/lists.sql:489 (returns empty array, count at :548) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 7 | 265 | search + status filter empty | GET /admin/price-lists?q=new&status[]=draft | COVERED | native/admin/pricing/lists.sql:489 (status[] filter at :541) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 8 | 276 | search + status filter match | GET /admin/price-lists?q=new&status[]=active | COVERED | native/admin/pricing/lists.sql:489 (status[] filter at :541) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 9 | 294 | (SKIPPED in Medusa) lists only with customer_group | -- | -- | skipped upstream | -- |
| 10 | 314 | removes configuration with update | POST /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:605 shop.api_pricebatch_update | no executed proof (suite not listed in upstream/confirmed.txt) |
| 11 | 327 | updates a price list | POST /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:605 shop.api_pricebatch_update | no executed proof (suite not listed in upstream/confirmed.txt) |
| 12 | 364 | updates price amount and currency via batch | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:788 shop.api_pricebatch_prices_batch → :660 shop.pricing_lists_batch | no executed proof (suite not listed in upstream/confirmed.txt) |
| 13 | 411 | batch create without override | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:788 shop.api_pricebatch_prices_batch → :660 shop.pricing_lists_batch | no executed proof (suite not listed in upstream/confirmed.txt) |
| 14 | 522 | batch create with upsert (override) | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:660 shop.pricing_lists_batch (upsert path) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 15 | 589 | batch create with region_id rule | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:660 shop.pricing_lists_batch (rules) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 16 | 683 | deletes a price list | DELETE /admin/price-lists/:id | COVERED | native/admin/pricing/lists.sql:641 shop.api_pricebatch_delete | no executed proof (suite not listed in upstream/confirmed.txt) |
| 17 | 708 | cascade: variant delete clears prices | DELETE /admin/products/:id/variants/:id | PARTIAL | native/admin/pricing/lists.sql:224-227 (pricing_lists_anchor joins `v.deleted_at IS NULL`) | Physical row deletion on variant delete; current implementation hides orphans via JOIN but rows persist in price table. no executed proof (suite not listed in upstream/confirmed.txt) |
| 18 | 726 | batch delete prices | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:788 shop.api_pricebatch_prices_batch → :660 shop.pricing_lists_batch (delete action retires via :631 shop.pricing_lists_retire_prices) | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster 2: Price List RBAC (price-list/admin/rbac.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 19 | 115 | forbids batch create/update/delete without price policies | POST /admin/price-lists/:id/prices/batch | COVERED | native/admin/pricing/lists.sql:788 shop.api_pricebatch_prices_batch + native/admin/lane-rbac-admin/00_policy_map.sql:74-77 (route 862 price_list:update, price create/update/delete per array) enforced at 10_authorization_gate.sql:101 | no executed proof (suite not listed in upstream/confirmed.txt) |
| 20 | 155 | forbids removing product prices without price:delete | POST /admin/price-lists/:id/products | COVERED | native/admin/pricing/lists.sql:793 shop.api_pricebatch_products + native/admin/lane-rbac-admin/00_policy_map.sql:79-80 (route 863 price:delete gated on `remove`) enforced at 10_authorization_gate.sql:101 | no executed proof (suite not listed in upstream/confirmed.txt) |
| 21 | 168 | forbids creating price list with prices without price:create | POST /admin/price-lists | COVERED | native/admin/pricing/lists.sql:363 shop.api_pricelists_create + native/admin/lane-rbac-admin/00_policy_map.sql:69-70 (route 170 price_list:create, price:create gated on `prices`) enforced at 10_authorization_gate.sql:101 | no executed proof (suite not listed in upstream/confirmed.txt) |
| 22 | 195 | allows price writes with price policies | POST /admin/price-lists/:id/prices/batch + products | COVERED | native/admin/pricing/lists.sql:788 shop.api_pricebatch_prices_batch, native/admin/pricing/lists.sql:793 shop.api_pricebatch_products | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster 3: Price Preferences (price-preference/admin/price-preference.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 23 | 48 | creates a price preference | POST /admin/price-preferences | COVERED | native/admin/pricing/rates.sql:344 shop.api_post_price_preferences | -- |
| 24 | 70 | creates with false tax inclusivity default | POST /admin/price-preferences | COVERED | native/admin/pricing/rates.sql:344 → :266 shop.pricing_rates_preference_save (`coalesce(inclusive, false)` at :329) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 25 | 93 | returns a list of price preferences | GET /admin/price-preferences | COVERED | native/admin/pricing/rates.sql:208 shop.api_get_price_preferences | no executed proof (suite not listed in upstream/confirmed.txt) |
| 26 | 113 | filters by attribute | GET /admin/price-preferences?attribute=region_id | COVERED | native/admin/pricing/rates.sql:208 (attribute filter at :237) | no executed proof (suite not listed in upstream/confirmed.txt) |
| 27 | 132 | returns by :id | GET /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:248 shop.api_get_price_preferences_one | -- |
| 28 | 151 | updates a price preference | POST /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:349 shop.api_post_price_preferences_one | no executed proof (suite not listed in upstream/confirmed.txt) |
| 29 | 172 | updates tax inclusivity only | POST /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:349 (partial update) | -- |
| 30 | 194 | deletes a price preference | DELETE /admin/price-preferences/:id | COVERED | native/admin/pricing/rates.sql:354 shop.api_delete_price_preferences_one | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster 4: Currencies (currency/admin/currency.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 31 | 21 | retrieves currencies | GET /admin/currencies?order=code | COVERED | native/admin/pricing/locales.sql:422 shop.api_get_currencies → :308 shop.pricing_locales_catalog | no executed proof (suite not listed in upstream/confirmed.txt); no currency parity suite exists on disk |
| 32 | 51 | filters by q=Haitian | GET /admin/currencies?q=Haitian | COVERED | native/admin/pricing/locales.sql:422 (q needle at :320) | no executed proof (suite not listed in upstream/confirmed.txt); no currency parity suite exists on disk |
| 33 | 67 | filters by q=us | GET /admin/currencies?q=us | COVERED | native/admin/pricing/locales.sql:422 (q needle at :320) | no executed proof (suite not listed in upstream/confirmed.txt); no currency parity suite exists on disk |

## Cluster 5: Tax Regions (tax-region/admin/tax-region.spec.ts)

| # | Spec line | Declaration | Method & Path | Status | Evidence file & line | Still required |
|---|-----------|-------------|---------------|--------|---------------------|----------------|
| 34 | 56 | updates tax region fields | POST /admin/tax-regions/:id | COVERED | native/admin/pricing/zones.sql:223 shop.api_post_tax_regions_id | -- |
| 35 | 106 | creates province without provider | POST /admin/tax-regions | COVERED | native/admin/pricing/zones.sql:167 shop.api_zones_create (parent_id path) | -- |
| 36 | 128 | fails to create country without provider | POST /admin/tax-regions | COVERED | native/admin/pricing/zones.sql:167 (provider-required clause at :194, reject 400 at :196) | Medusa-style error message string "Provider is required when creating a non-province tax region" |
| 37 | 149 | 404 for nonexistent tax region | POST /admin/tax-regions/does-not-exist | COVERED | native/admin/pricing/zones.sql:223 (reject 404 at :241) | Medusa-style error message string 'TaxRegion with id "does-not-exist" not found' |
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
| 47 | 252 | fails to delete default sales channel | DELETE /admin/sales-channels/:id | PARTIAL | native/admin/catalog/channels.sql:200 shop.api_delete_sales_channels_one (line 215 clears default ref) | Native silently clears default_sales_channel_id instead of refusing with error "Cannot delete default sales channels: $id". no executed proof (suite not listed in upstream/confirmed.txt) — the registered sales-channel suite's ranges stop at 248 and resume at 280, skipping spec line 252 |
| 48 | 280 | deletes sales channel | DELETE /admin/sales-channels/:id | COVERED | native/admin/catalog/channels.sql:200 shop.api_delete_sales_channels_one | -- |
| 49 | 318 | delete clears channel associations | DELETE /admin/sales-channels/:id | COVERED | native/admin/catalog/channels.sql:200 (cascades product links, stock location links) | -- |
| 50 | 380 | adds products to sales channel | POST /admin/sales-channels/:id/products | COVERED | native/admin/catalog/channels.sql:258 shop.api_post_sales_channels_one_products | -- |
| 51 | 420 | removes products from sales channel | POST /admin/sales-channels/:id/products | COVERED | native/admin/catalog/channels.sql:258 shop.api_post_sales_channels_one_products | -- |
| 52 | 493 | lists channels by publishable key | GET /admin/sales-channels?publishable_key_id=$id | COVERED | native/admin/catalog/channels.sql:80 (publishable_key_id filter via shop.catalog_channel_matches_key at line 17) | -- |
| 53 | 516 | lists channels filtered by location_id | GET /admin/sales-channels?location_id=$id | COVERED | native/admin/catalog/channels.sql:80 (location_id EXISTS filter at :114-118, not via shop.catalog_channel_detail) | -- |

## Summary

| Status | Count |
|--------|-------|
| COVERED | 49 |
| PARTIAL | 2 |
| MISSING | 1 |
| Skipped (upstream) | 1 |
| **Total** | **53** |

### PARTIAL items

1. **#17** -- Variant delete cascade: native hides orphaned prices via the `v.deleted_at IS NULL` join in `shop.pricing_lists_anchor` (lists.sql:224-227) but does not physically delete rows from the price table.
2. **#47** -- Default sales channel delete protection: native silently clears default_sales_channel_id (channels.sql:215); Medusa refuses with error message.

### Evidence notes

- Native load path: `native/install.sh:5` installs `native/sql/*.sql` and `native/admin/*/*.sql`. `native/admin/pricing/*.sql` and `native/admin/lane-rbac-admin/*.sql` match and load. Lines 7-8 skip every other `native/admin/p[0-9][0-9]_*` directory (only `p13_inventory` and `p19_workflow` survive), so `native/admin/p16_pricing/p16_sql_policy.sql` is inert by construction and is no longer cited here.
- Price-list RBAC chain, verified end to end: `native/admin_bridge.blood:160` calls `shop.admin_request` (defined `native/sql/91_admin.sql:32`, 10 arguments), which matches the `shape` literal at `10_authorization_gate.sql:79`, so the guard splice at `:101` installs rather than silently returning. `shop.p01_refused` (`:33`) reads `public.rbac_route_policy`, created in `native/sql/99_parity_lanes.sql:269`. Routes 170/862/863 are the same operation numbers dispatched at `native/sql/91_admin.sql:324,340,341`. Rows 19-21 were therefore promoted from PARTIAL: the earlier "single admin flag / enforcement not wired" rationale was false, because `00_policy_map.sql:69-80` already carries per-action `price:create/update/delete` grants with `when_key` conditionals, which is the upstream `authorizeIfNecessary` equivalent.
- Top-level `admin/operations.blood` is overwritten in native builds (`run.sh:130` copies `native/storage.blood` and `native/admin_bridge.blood` over the built admin package), so it is not valid evidence for any native row.
- Handler reachability was checked independently: `grep -c "result := shop.<fn>(" native/sql/91_admin.sql` returns exactly 1 for all 22 named handlers in this ledger, so every COVERED row sits on a loaded file and a reachable dispatch arm.
- Executed proof is tracked as a separate axis from status. 30 rows (1-8, 10-22, 24, 25, 26, 28, 30, 31, 32, 33, 47) carry `no executed proof (suite not listed in upstream/confirmed.txt)`. Clusters 1, 2 and 4 are the bulk: `upstream/parity/price-list/` and `upstream/parity/rbac-admin-writes/` both have `run.test.mjs` on disk but neither name appears in `upstream/confirmed.txt`, and no currency suite exists at all.
- Two partial-registration results worth noting, found by diffing each row's spec line against `ranges.json` rather than trusting the suite name: `price-preference` IS registered but its ranges (48-68, 132-147, 172-190) only prove rows 23, 27 and 29; rows 24, 25, 26, 28 and 30 belong to the unregistered `price-preference-crud`. And `sales-channel` IS registered but its ranges stop at 248 and resume at 280, leaving row 47 (spec line 252) unproven. `tax-region` (rows 34-37) is fully registered and fully ranged.

### MISSING items

1. **#38** -- updateTaxRegionsWorkflow empty input: Medusa internal workflow test; no workflow engine equivalent in native.
