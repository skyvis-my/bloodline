# p16 Pricing -- Upstream Contracts (Medusa 2.25.6)

Source: `/tmp/medusa-ref/integration-tests/http/__tests__` and `/tmp/medusa-ref/packages/medusa/src/api/admin`.

## Cluster 1: Price Lists (price-list/admin/price-list.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status |
|---|------|-------------|---------------|--------------|----------------|--------|
| 1 | 118 | creates a price list | POST /admin/price-lists?fields=prices.*,prices.price_set.*,prices.price_set.variant.* | `{title, description, type:"sale", status:"active", starts_at, ends_at, rules:{"customer.groups.id":[...]}, prices:[{amount, currency_code, variant_id}, {amount, currency_code, rules:{region_id}, variant_id}]}` | `{price_list:{id, title, description, type, status, starts_at, ends_at, rules, prices:[{id, amount, currency_code, variant_id}]}}` | 200 |
| 2 | 183 | returns a price list by :id | GET /admin/price-lists/:id | (none) | `{price_list:{id, title, description, type, status, starts_at, ends_at, created_at, updated_at}}` -- no `prices` unless fields request them | 200 |
| 3 | 207 | returns a list of price lists | GET /admin/price-lists | (none) | `{price_lists:[{id},...], count, offset, limit}` | 200 |
| 4 | 224 | search by name | GET /admin/price-lists?q=new | (none) | `{price_lists:[{title}], count:1}` | 200 |
| 5 | 239 | search by description | GET /admin/price-lists?q=50% | (none) | `{price_lists:[{id}], count:1}` | 200 |
| 6 | 254 | search returns empty | GET /admin/price-lists?q=blablabla | (none) | `{price_lists:[], count:0}` | 200 |
| 7 | 265 | search + status filter empty | GET /admin/price-lists?q=new&status[]=draft | (none) | `{price_lists:[], count:0}` | 200 |
| 8 | 276 | search + status filter match | GET /admin/price-lists?q=new&status[]=active | (none) | `{price_lists:[{title:"New sale", status:"active"}], count:1}` | 200 |
| 9 | 294 | (SKIPPED) lists only price lists with customer_group | GET /admin/price-lists?customer_groups[]=... | (none) | -- | skipped |
| 10 | 314 | removes configuration with update | POST /admin/price-lists/:id | `{ends_at:null, starts_at:null, rules:{}}` | `{price_list:{starts_at:falsy, ends_at:falsy, rules:{}}}` | 200 |
| 11 | 327 | updates a price list | POST /admin/price-lists/:id | `{title, description, type:"sale", status:"draft", starts_at, ends_at, rules:{"customer.groups.id":[...]}}` | `{price_list:{id, title, description, type, status, starts_at, ends_at, rules, created_at, updated_at}}` | 200 |
| 12 | 364 | updates price amount and currency via batch | POST /admin/price-lists/:id/prices/batch | `{update:[{id, amount:250, currency_code:"eur", variant_id}]}` | Verified via subsequent GET /admin/price-lists/:id/prices: `[{amount:100,currency_code:"usd",...},{amount:250,currency_code:"eur",...}]` | 200 |
| 13 | 411 | batch create without override | POST /admin/price-lists/:id/prices/batch | `{create:[{amount:45,currency_code:"usd",variant_id,min_quantity:1001,max_quantity:2000},...]}` | GET prices returns 5 entries (2 original + 3 new); each has `price_set.variant.id` | 200 |
| 14 | 522 | batch create with upsert (override) | POST /admin/price-lists/:id/prices/batch | `{create:[{amount:45,...,min_quantity:1,max_quantity:100},{amount:35,...,min_quantity:101,max_quantity:500}]}` | GET prices returns 2 entries (upserted replacements) | 200 |
| 15 | 589 | batch create with region_id rule | POST /admin/price-lists/:id/prices/batch | `{create:[{amount:100,variant_id,currency_code:"eur",rules:{region_id}},{amount:200,variant_id,currency_code:"eur"}]}` | GET prices returns 4; region-scoped price has `price_rules:[{attribute:"region_id",value}]` | 200 |
| 16 | 683 | deletes a price list | DELETE /admin/price-lists/:id | (none) | `{id, object:"price_list", deleted:true}` then GET returns 404 | 200 |
| 17 | 708 | cascade: variant delete clears prices | DELETE /admin/products/:id/variants/:id then GET /admin/price-lists/:id/prices | (none) | `{prices:[], length:0}` | 200 |
| 18 | 726 | batch delete prices | POST /admin/price-lists/:id/prices/batch | `{delete:[price_id]}` | GET prices returns remaining 1 entry | 200 |

## Cluster 2: Price List RBAC (price-list/admin/rbac.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status |
|---|------|-------------|---------------|--------------|----------------|--------|
| 19 | 115 | forbids batch create/update/delete without price policies | POST /admin/price-lists/:id/prices/batch (3x: create, update, delete) | `{create:[...]}`, `{update:[...]}`, `{delete:[...]}` | 403 for each; original prices unchanged | 403 |
| 20 | 155 | forbids removing product prices without price:delete | POST /admin/price-lists/:id/products | `{remove:[product_id]}` | 403; prices unchanged | 403 |
| 21 | 168 | forbids creating price list with prices without price:create | POST /admin/price-lists | `{title, prices:[{amount,currency_code,variant_id}]}` | 403 with prices; 200 with empty prices array | 403/200 |
| 22 | 195 | allows price writes with price policies | POST /admin/price-lists/:id/prices/batch + POST /admin/price-lists/:id/products | `{create:[...],update:[...]}` then `{remove:[product_id]}` | 200 for both; prices emptied after product removal | 200 |

## Cluster 3: Price Preferences (price-preference/admin/price-preference.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status |
|---|------|-------------|---------------|--------------|----------------|--------|
| 23 | 48 | creates a price preference | POST /admin/price-preferences | `{attribute:"region_id", value:"region-2", is_tax_inclusive:true}` | `{price_preference:{attribute, value, is_tax_inclusive:true}}` | 200 |
| 24 | 70 | creates with false tax inclusivity default | POST /admin/price-preferences | `{attribute:"region_id", value:"region-2"}` | `{price_preference:{attribute, value, is_tax_inclusive:false}}` | 200 |
| 25 | 93 | returns a list of price preferences | GET /admin/price-preferences | (none) | `{price_preferences:[{attribute,value,is_tax_inclusive},...]}` | 200 |
| 26 | 113 | filters by attribute | GET /admin/price-preferences?attribute=region_id | (none) | `{price_preferences:[{attribute:"region_id",...}]}` | 200 |
| 27 | 132 | returns by :id | GET /admin/price-preferences/:id | (none) | `{price_preference:{attribute, value, is_tax_inclusive}}` | 200 |
| 28 | 151 | updates a price preference | POST /admin/price-preferences/:id | `{attribute:"region_id", value:"region-2", is_tax_inclusive:false}` | `{price_preference:{attribute, value:"region-2", is_tax_inclusive:false}}` | 200 |
| 29 | 172 | updates tax inclusivity only | POST /admin/price-preferences/:id | `{is_tax_inclusive:false}` | `{price_preference:{attribute:"region_id", value:"region-1", is_tax_inclusive:false}}` | 200 |
| 30 | 194 | deletes a price preference | DELETE /admin/price-preferences/:id | (none) | `{id, object:"price_preference", deleted:true}` | 200 |

## Cluster 4: Currencies (currency/admin/currency.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status |
|---|------|-------------|---------------|--------------|----------------|--------|
| 31 | 21 | retrieves currencies | GET /admin/currencies?order=code | (none) | `{currencies:[128 entries], count, offset, limit}` includes `{code:"awg",name:"Aruban Florin"}`, `{code:"usd",name:"US Dollar"}`, etc. | 200 |
| 32 | 51 | filters by q=Haitian | GET /admin/currencies?q=Haitian | (none) | `{currencies:[{code:"htg",name:"Haitian Gourde",decimal_digits:2}]}` | 200 |
| 33 | 67 | filters by q=us | GET /admin/currencies?q=us&order=code | (none) | `{currencies:[{code:"aud",...},{code:"byn",...},{code:"rub",...},{code:"usd",...}]}` | 200 |

## Cluster 5: Tax Regions (tax-region/admin/tax-region.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status |
|---|------|-------------|---------------|--------------|----------------|--------|
| 34 | 56 | updates tax region fields | POST /admin/tax-regions/:id | `{province_code:"ny", metadata:{test:"updated"}}` then partial updates | `{tax_region:{id, province_code, metadata}}` -- partial updates preserve other fields | 200 |
| 35 | 106 | creates province without provider | POST /admin/tax-regions | `{country_code:"us", parent_id, province_code:"ny"}` | `{tax_region:{id, country_code:"us", province_code:"ny", provider_id:null}}` | 200 |
| 36 | 128 | fails to create country without provider | POST /admin/tax-regions | `{country_code:"uk"}` | `{message:"Invalid request: Provider is required when creating a non-province tax region.", type:"invalid_data"}` | 400 |
| 37 | 149 | 404 for nonexistent tax region | POST /admin/tax-regions/does-not-exist | `{province_code:"ny", metadata:{test:"updated"}}` | `{message:'TaxRegion with id "does-not-exist" not found', type:"not_found"}` | 404 |
| 38 | 169 | (workflow) updateTaxRegionsWorkflow empty input | (internal workflow, not HTTP) | `[]` | `result: []`; listTaxRegions not called | N/A |

## Cluster 6: Sales Channels (sales-channel/admin/sales-channel.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status |
|---|------|-------------|---------------|--------------|----------------|--------|
| 39 | 46 | retrieves sales channel by :id | GET /admin/sales-channels/:id | (none) | `{sales_channel:{id, name, description, created_at, updated_at}}` | 200 |
| 40 | 67 | lists sales channels | GET /admin/sales-channels | (none) | `{sales_channels:[...3 including default...], count, offset, limit}` | 200 |
| 41 | 89 | lists with q filter | GET /admin/sales-channels?q=2 | (none) | `{count:1, limit:20, offset:0, sales_channels:[{id, name, description, is_disabled:false, deleted_at:null, created_at, updated_at}]}` | 200 |
| 42 | 116 | lists with name property filter | GET /admin/sales-channels?name=test+name | (none) | `{count:1, limit:20, offset:0, sales_channels:[{...}]}` | 200 |
| 43 | 143 | searches sales channels | GET /admin/sales-channels?q=fetch | (none) | `{sales_channels:[{name:"first channel"}]}` | 200 |
| 44 | 171 | updates sales channel properties | POST /admin/sales-channels/:id | `{name:"updated name", description:"updated description", is_disabled:true}` | `{sales_channel:{id, name, description, is_disabled, created_at, updated_at}}` | 200 |
| 45 | 199 | creates disabled sales channel | POST /admin/sales-channels | `{name:"sales channel name", is_disabled:true}` | `{sales_channel:{name, is_disabled:true}}` | 200 |
| 46 | 224 | creates sales channel | POST /admin/sales-channels | `{name:"sales channel name", description:"sales channel description"}` | `{sales_channel:{name, description, is_disabled:false}}` | 200 |
| 47 | 252 | fails to delete default sales channel | DELETE /admin/sales-channels/:id | (none) | Error: `"Cannot delete default sales channels: $id"` | error |
| 48 | 280 | deletes sales channel | DELETE /admin/sales-channels/:id | (none) | `{deleted:true, id, object:"sales-channel"}` then GET returns `{type:"not_found"}` | 200 |
| 49 | 318 | delete clears channel associations | DELETE /admin/sales-channels/:id (after stock-location link) | (none) | Stock location's sales_channels drops from 2 to 1 | 200 |
| 50 | 380 | adds products to sales channel | POST /admin/sales-channels/:id/products | `{add:[product_id]}` | `{sales_channel:{id, name, description, is_disabled:false, created_at, updated_at, deleted_at:null}}`; product.sales_channels has 1 entry | 200 |
| 51 | 420 | removes products from sales channel | POST /admin/sales-channels/:id/products | `{remove:[product_id]}` | `{sales_channel:{...}}`; product.sales_channels has 0 entries | 200 |
| 52 | 493 | lists channels by publishable key | GET /admin/sales-channels?q=2&publishable_key_id=$id | (none) | `{sales_channels:[{id, deleted_at:null, name, description, is_disabled:false}]}` | 200 |
| 53 | 516 | lists channels filtered by location_id | GET /admin/sales-channels?location_id=$id | (none) | `{count:1, sales_channels:[{id}]}` | 200 |

## Response-Shape Notes

### Price List response envelope
- Create/update/get: `{price_list: {...}}` -- single object under `price_list` key.
- List: `{price_lists: [...], count, offset, limit}` -- paginated.
- Delete: `{id, object:"price_list", deleted:true}`.
- Prices sub-resource: `{prices: [...], count, offset, limit}` -- each price has `id, amount, currency_code, min_quantity, max_quantity, price_set:{id, variant:{id}}`, and optionally `price_rules:[{attribute, value}]`.
- Batch prices response: `{created:[...], updated:[...], deleted:{ids, object:"price", deleted:true}}`.
- Prices are NOT returned in the price list object unless explicitly requested via `fields` query param.
- Amounts are in major units (Medusa convention for price list entries).

### Price Preference response envelope
- Create/update/get: `{price_preference: {id, attribute, value, is_tax_inclusive}}`.
- List: `{price_preferences: [...], count, offset, limit}`.
- Delete: `{id, object:"price_preference", deleted:true}`.
- `is_tax_inclusive` defaults to `false` when omitted from creation.

### Currency response envelope
- Read-only catalog of 128 entries.
- List: `{currencies: [{code, name, symbol, symbol_native, decimal_digits}], count, offset, limit}`.
- Supports `q` search across name and code, and `order` parameter.

### Tax Region response envelope
- Create/update/get: `{tax_region: {id, country_code, province_code, parent_id, provider_id, metadata, children}}`.
- List: `{tax_regions: [...], count, offset, limit}`.
- Delete: `{id, object:"tax_region", deleted:true}`.
- Country-level regions require `provider_id`; province-level regions (with `parent_id`) may omit it.
- Partial updates: only supplied fields change; others are preserved.

### Sales Channel response envelope
- Create/update/get: `{sales_channel: {id, name, description, is_disabled, created_at, updated_at, deleted_at}}`.
- List: `{sales_channels: [...], count, offset, limit}`.
- Delete: `{id, object:"sales-channel", deleted:true}`.
- Product link: POST `{add:[...], remove:[...]}` returns the updated sales channel object.
- Default sales channels cannot be deleted (error message: "Cannot delete default sales channels: $id").
- List supports `q` (search by name/description), `name` (exact property filter), `publishable_key_id`, and `location_id` filters.
- The default sales channel is created automatically; listing returns 3 when 2 custom channels exist.

### RBAC notes
- Price list operations require `price_list:read`, `price_list:create`, `price_list:update` policies.
- Price batch operations additionally require `price:create`, `price:update`, `price:delete`.
- A user with price_list policies but not price policies can create a price list without prices (200) but cannot batch-write prices (403).
- Product removal from price lists requires `price:delete`.
