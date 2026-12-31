# p14 Declaration Ledger - Fulfillment sets, providers, stock locations, shipping options and profiles

73 active upstream declarations across 11 Medusa 2.25.6 integration specs. 2 skipped (C20, C22) are excluded.

## Audit note (this pass)

Status is the **implementation column**: a row is COVERED when a live native handler exists on the loaded
path with a reachable entry (an arm in `native/sql/91_admin.sql` `CASE route`, or a `WHEN '<name>'` arm in
`native/sql/90_request.sql`), and the cited handler was personally opened and read. PARTIAL = the route
works but a named behaviour gap remains. MISSING = nothing reachable implements the contract. Executed
registered-suite proof is a **separate axis**, not required for COVERED; where a row has no executed proof
the phrase `no executed proof (suite not listed in upstream/confirmed.txt)` is recorded in "Still required".
The status-definition/legend wording was left as found (this file carries no separate legend line).

Loading rule (`native/install.sh` `install_commerce_schema`): loads `native/sql/*.sql` + `native/admin/*/*.sql`,
skipping every `native/admin/p[0-9][0-9]_*` except `p13_inventory`/`p19_workflow`. So `native/admin/shipping/`,
`native/admin/catalog/` and `native/sql/` load; `native/admin/p14_shipping/` does **not** — anything that lives
only there (e.g. `p14_sql_validate.sql`) is dead code, never evidence. `native/admin/lane-rbac-admin/` is not a
`p[0-9][0-9]_` dir, so it loads after `native/sql/91_admin.sql` and its `10_authorization_gate.sql:95`
`CREATE OR REPLACE FUNCTION shop.admin_request` rewrites the dispatcher with a `p01_refused → '403'` guard,
making RBAC deny live for **every** admin arm (relevant to A6/A7; policy in `00_policy_map.sql`).

Two prior-citation classes were void and were replaced by the real handler they were standing in for, not
used to change status:
- `p14_read_checks.blood` / `p14_deny_checks.blood` — **do not exist anywhere** (`find native -name
  '*_checks.blood'` → nothing). 18 COVERED rows cited them.
- `p14_sql_validate.sql` (`shop.p14_geo_zone_type_valid`, `shop.p14_store_shipping_options_query_validate`, …)
  — exists only in the unloaded `native/admin/p14_shipping/` dir, so those functions are never installed.

Judging each row against the loaded source, **all 18 phantom-citing COVERED rows sit on top of a genuinely
loaded handler + dispatch arm** (the phantom file was a second, void citation, not the only one) — so none of
them cites "nothing real". The `.blood` files (`sets.blood`, `layouts.blood`, `options.blood`,
`catalog/locations.blood`, `profiles.blood`) are source handlers, staged only as prototype-trial harnesses
(`run.sh:144-149`, behind `trial`+`prototype`; top-level `admin/*.blood` discarded at `run.sh:130`;
`native/admin/operations.blood` absent) — they are design, not executed proof.

Executed axis (one run, this session): `PGPORT=25006 SHOP_PORT=30206 sh run.sh parity
shipping-option-type shipping-profile` (`/tmp/commerce-parity2.d0420b/p14/parity-run.log`). The Medusa
reference leg errored (400 on fixture create; 4 option-type subtests cancelled) so parity-vs-reference did
not complete, but the native `market` server was healthy: `shipping-option-type` **4/4 PASS** (G1-G4 carry
executed proof); `shipping-profile` native **FAIL** — create OK then `GET /admin/shipping-profiles` returned
**503** (reference create 400) → H1 recorded PARTIAL on that named gap. `store-shipping-calculated` was not
re-run; per the parent's log it is **1/8** and unregistered, six cases blocked because store routes do not
admit `?fields=` (`admin/admission.blood:79` fails `.Missing` when `req.head.target.len !=
req.head.path_len` and the route lacks `.Query`), the eighth because `shipping_total` ignores shipping-promotion
netting. That is why the E-cluster rows carry named gaps rather than a handler's mere existence.

Registered-suite proof was checked **per row** against each suite's `ranges.json` for the specific upstream spec
line (not just suite registration): `shipping-option-type` ranges 47-71/73-91/93-111/115-130 cover G1-G4;
`shipping-profile` range 19-111 covers H1 (which still failed on the 503); every other in-lane cluster's suite
(`fulfillment-sets`, `rbac-admin-writes`, `shipping-option`, `store-shipping`, `store-shipping-calculated`,
`store-shipping-translation`) is authored but **not** in `confirmed.txt`, and B's `stock-location` /
`fulfillment-provider` specs have **no** authored suite or ranges anywhere. See the Summary for the three-state
backlog split (42 not-registered / 0 registered-outside-range / 22 no-suite-authored, plus H1 failed).

## Cluster A - Fulfillment sets and service zones (7 declarations)

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| fulfillment-sets.spec.ts:43 | A1: delete a fulfillment set | DELETE /admin/fulfillment-sets/:id | COVERED | Loaded `native/admin/shipping/18_sets.sql:472 shop.api_delete_fulfillment_sets_one` (cascades zones + location links, 404 via `shipping_zone_parent:248`); reachable `native/sql/91_admin.sql:452 WHEN 345`. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| fulfillment-sets.spec.ts:58 | A2: create/update/delete service zone | POST+POST+DELETE+GET /admin/fulfillment-sets/:id/service-zones | COVERED | Loaded `18_sets.sql:424/429/452 shop.api_zone_add/edit/drop` (via `shipping_zone_write`→`shipping_zone_cover`); reachable `91_admin.sql:464/465/466` (544/545/546). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| fulfillment-sets.spec.ts:237 | A3: invalid geo-zone type rejected | POST /admin/fulfillment-sets/:id/service-zones | COVERED | Type discriminator rejected in loaded `18_sets.sql:310` (`kind NOT IN ('country','province','city','zip') → reject 400`) inside `shipping_zone_cover:291`, reached by `api_zone_add` (arm 544). Prior `shop.p14_geo_zone_type_valid` citation was dead. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| fulfillment-sets.spec.ts:301 | A4: 404 when fulfillment set missing | DELETE /admin/fulfillment-sets/foo/service-zones/bar | COVERED | 404 in loaded `18_sets.sql:257 shop.shipping_zone_parent` (`IF NOT FOUND → reject 404`), used by `api_zone_drop`/`api_delete…`; reachable arms 546/345. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| fulfillment-sets.spec.ts:315 | A5: 404 when service zone missing | DELETE /admin/fulfillment-sets/:id/service-zones/foo | COVERED | Zone-existence 404 in loaded `18_sets.sql:462 shop.api_zone_drop` (`IF NOT FOUND → reject 404`); reachable `91_admin.sql:466` (546). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| fulfillment-sets-rbac.spec.ts:87 | A6: 403 without fulfillment_set:update | POST /admin/fulfillment-sets/:id/service-zones | COVERED | **Live generic RBAC gate** `native/admin/lane-rbac-admin/10_authorization_gate.sql:95` — a `CREATE OR REPLACE FUNCTION shop.admin_request` whose guard splice `:101` is `IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'; END IF;`, wrapping the dispatcher so it covers **all 440 admin arms** (loaded because `lane-rbac-admin` is not a `p[0-9][0-9]_` dir). Deny logic `:33-68` reads `rbac_route_policy`; route 544 policy `00_policy_map.sql:82-84` requires `fulfillment_set:update`/`service_zone:create`/`stock_location:update`; Catalog Editor holds only `fulfillment_set:read` (`:38`) → refused. Reachable arm 544 (`18_sets.sql:424 shop.api_zone_add`). | `no executed proof (suite not listed in upstream/confirmed.txt)` — `rbac-admin-writes` authors range 87-97 for this line but is unregistered. |
| fulfillment-sets-rbac.spec.ts:99 | A7: 200 with fulfillment_set:update | POST /admin/fulfillment-sets/:id/service-zones | COVERED | Same live gate: `10_authorization_gate.sql:101` returns non-403 when the seat holds the route-544 grants, so the normal handler `18_sets.sql:424 shop.api_zone_add` (arm 544) runs. Wide Operator holds all four ops on fulfillment_set/service_zone/stock_location (`00_policy_map.sql:46-52`), bound to subject `admin` at `:60`. | `no executed proof (suite not listed in upstream/confirmed.txt)` — `rbac-admin-writes` authors range 99-110 for this line but is unregistered. |

## Cluster B - Fulfillment providers and stock locations (22 declarations)

Handlers loaded (`native/admin/shipping/11_layouts.sql`, `native/admin/catalog/locations.sql`) with dispatch
arms as listed. Filters/cascade/associations were read in the loaded source (e.g. `api_locations_list:115-122`
implements name/q/sales_channel_id; `api_delete_stock_locations_one:279-296` cascades sets/providers/channels;
`api_fulfillmentcfg_location_channels:375-381` and `_providers:340-346` implement add+remove). None has
executed proof (no stock-location / fulfillment-provider suite is in `confirmed.txt`; the registered
`sales-channel` suite only hits these routes as its own fixture).

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| fulfillment-provider.spec.ts:29 | B1: list all fulfillment providers | GET /admin/fulfillment-providers | COVERED | Loaded `11_layouts.sql:212 shop.api_fulfillmentcfg_providers`; reachable `91_admin.sql:402` (800). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| fulfillment-provider.spec.ts:50 | B2: list providers scoped by stock_location_id | GET /admin/fulfillment-providers?stock_location_id=... | COVERED | Same handler; `stock_location_id` scoped via `shipping_provider_filters:184/236`; arm 800. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:73 | B3: create stock location with address | POST /admin/stock-locations | COVERED | Loaded `catalog/locations.sql:228 shop.api_locations_create` (address validated by `catalog_location_address:133`); reachable `91_admin.sql:69` (161). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:98 | B4: create with address metadata | POST /admin/stock-locations | COVERED | Same handler; address `metadata` object validated `locations.sql:140`; arm 161. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:131 | B5: create and retrieve with metadata | POST+GET /admin/stock-locations | COVERED | `api_locations_create:228` (161) + `api_locations_get:73` (160). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:174 | B6: list stock locations | GET /admin/stock-locations | COVERED | Loaded `api_locations_list:93`; reachable `91_admin.sql:67` (159). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:187 | B7: filter by name | GET /admin/stock-locations?name=... | COVERED | Exact-name filter `locations.sql:115`; arm 159. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:199 | B8: filter by q partial name | GET /admin/stock-locations?q=... | COVERED | Partial-name `strpos(lower(...))` `locations.sql:116`; arm 159. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:211 | B9: filter by sales_channel_id | GET /admin/stock-locations?sales_channel_id=... | COVERED | sales_channel_id EXISTS filter `locations.sql:117-122`; arm 159. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:233 | B10: update stock location name | POST /admin/stock-locations/:id | COVERED | Loaded `api_post_stock_locations_one:252`→`catalog_location_save`; reachable `91_admin.sql:132` (419). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:245 | B11: update address preserves id | POST /admin/stock-locations/:id (twice) | COVERED | Same handler; address row reused in `catalog_location_save`; arm 419. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:297 | B12: update address metadata | POST /admin/stock-locations/:id | COVERED | Same handler + address-metadata validation; arm 419. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:326 | B13: get a stock location | GET /admin/stock-locations/:id | COVERED | Loaded `api_locations_get:73`; reachable `91_admin.sql:68` (160). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:338 | B14: 404 when location not found | GET /admin/stock-locations/does-not-exist | COVERED | 404 in `api_locations_get` (owned_read reject); arm 160. Prior `p14_deny_checks.blood` phantom. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:352 | B15: delete stock location | DELETE /admin/stock-locations/:id | COVERED | Loaded `api_delete_stock_locations_one:265`; reachable `91_admin.sql:133` (420). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:376 | B16: delete cascades associations | DELETE /admin/stock-locations/:id | COVERED | Cascade to fulfillment sets/providers/sales-channels/addresses `locations.sql:279-296`; arm 420. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:399 | B17: add sales channels | POST /admin/stock-locations/:id/sales-channels | COVERED | Add branch `locations.sql:378-381` in `api_fulfillmentcfg_location_channels:358`; reachable `91_admin.sql:82` (804). Registered `sales-channel` suite exercises this route as fixture. | `no executed proof (suite not listed in upstream/confirmed.txt)` (of the stock-location declaration) |
| stock-location.spec.ts:421 | B18: remove sales channels | POST /admin/stock-locations/:id/sales-channels | COVERED | Remove branch `locations.sql:375-377`; arm 804. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:435 | B19: create fulfillment set for location, cascade delete | POST+DELETE /admin/stock-locations/:id/fulfillment-sets | COVERED | Loaded `api_fulfillmentcfg_location_sets:391`; reachable `91_admin.sql:81` (803). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location.spec.ts:462 | B20: validation error on wrong input | POST /admin/stock-locations/:id/fulfillment-sets | COVERED | Body validation `locations.sql:400-405` in `api_fulfillmentcfg_location_sets`; arm 803. Prior `p14_read_checks.blood` phantom. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location/fulfillment-provider.spec.ts:35 | B21: add fulfillment provider | POST /admin/stock-locations/:id/fulfillment-providers | COVERED | Add branch `locations.sql:343-346` in `api_fulfillmentcfg_location_providers:326`; reachable `91_admin.sql:80` (802). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| stock-location/fulfillment-provider.spec.ts:51 | B22: remove fulfillment provider | POST /admin/stock-locations/:id/fulfillment-providers | COVERED | Remove branch `locations.sql:340-342`; arm 802. | `no executed proof (suite not listed in upstream/confirmed.txt)` |

## Cluster C - Admin shipping options lifecycle (20 active declarations, 2 skipped)

Handlers loaded (`native/admin/shipping/19_options.sql`) with arms 376-380/820. Validations were read in the
loaded source: required fields + type/type_id exclusivity in `shipping_option_write:431-461`, provider-enabled
+ location-attach in `:488-503`, price-rule attribute/operator/value whitelist in `shipping_option_priced:304-311`.
Covering suite `shipping-option` is not in `confirmed.txt` (lead blast-radius scored it 20/20; still no executed
proof here). All rows COVERED on the implementation column.

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/admin/shipping-option.spec.ts:112 | C1: filter by stock_location_id (list) | POST+GET /admin/shipping-options | COVERED | Loaded `api_get_shipping_options:179`; stock_location_id EXISTS filter `19_options.sql:197-201`; reachable `91_admin.sql:453` (376). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:148 | C2: soft-deleted with with_deleted | POST+DELETE+GET /admin/shipping-options | COVERED | `with_deleted` whitelist+validate `19_options.sql:170` (inside `shipping_option_query:135`) and usage `:191` (inside `api_get_shipping_options:179`); arm 376. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:192 | C3: filter by stock_location_id (retrieve) | POST+GET /admin/shipping-options/:id | COVERED | Loaded `api_get_shipping_options_one:215`; reachable `91_admin.sql:454` (377). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:340 | C4: retrieve with metadata | POST+GET /admin/shipping-options/:id | COVERED | metadata projected by `shipping_option_document:110`; `metadata`/`type_id` sit in the `allowed_fields` whitelist `shipping_option_query:143`; retrieve via `api_get_shipping_options_one:215` (arm 377). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:390 | C5: missing required fields | POST /admin/shipping-options | COVERED | Required-field refuse `19_options.sql:431-436` (service_zone_id/shipping_profile_id/price_type) + `:453` (provider_id/prices), reached via `api_post_shipping_options:553` (arm 378). Prior `p14_read_checks.blood` phantom. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:410 | C6: create shipping option | POST /admin/shipping-options | COVERED | Loaded `api_post_shipping_options:553`→`shipping_option_write(creating=true)`; reachable `91_admin.sql:455` (378). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:511 | C7: create with type_id | POST /admin/shipping-options | COVERED | `type_id` accepted + looked up `19_options.sql:509-512`; arm 378. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:608 | C8: non-whitelisted price rule attribute | POST /admin/shipping-options | COVERED | Attribute whitelist `19_options.sql:306` (`rule->>'attribute' IS DISTINCT FROM 'item_total' → reject 400`) in `shipping_option_priced:244`; arm 378. Prior `p14_sql_validate.sql` dead. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:646 | C9: non-whitelisted price rule operator | POST /admin/shipping-options | COVERED | Operator enum `19_options.sql:307` (`NOT IN ('eq','gt','lt','gte','lte','ne') → reject 400`); arm 378. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:684 | C10: string value in price rule | POST /admin/shipping-options | COVERED | Numeric-value check `19_options.sql:308-309` (`jsonb_typeof(value) IS DISTINCT FROM 'number' → reject 400`); arm 378. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:722 | C11: provider not enabled on location | POST /admin/shipping-options | COVERED | Provider-enabled + location-attach `19_options.sql:488-503` (refuse "not enabled for the service location"); arm 378. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:757 | C12: both type and type_id missing | POST /admin/shipping-options | COVERED | neither-given refuse `19_options.sql:438-440` ("Exactly one of type or type_id must be provided") inside `shipping_option_write:390`; arm 378. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:787 | C13: both type and type_id defined | POST /admin/shipping-options | COVERED | both-given ELSIF refuse `19_options.sql:442-444` ("Only one of type or type_id can be provided") inside `shipping_option_write:390`; arm 378. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:825 | C14: update shipping option | POST /admin/shipping-options/:id | COVERED | Loaded `api_post_shipping_options_one:558`→`shipping_option_write(creating=false)`; reachable `91_admin.sql:456` (379). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:1005 | C15: update with type_id | POST /admin/shipping-options/:id | COVERED | `type_id` update path `19_options.sql:509-512`; arm 379. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:1073 | C16: update without type | POST /admin/shipping-options/:id | COVERED | Type omission keeps `held.shipping_option_type_id` `19_options.sql:513-514`; arm 379. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:1134 | C17: provider not on service location (update) | POST /admin/shipping-options/:id | COVERED | Same provider-enable/location-attach `:488-503`; arm 379. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:1185 | C18: both type and type_id on update | POST /admin/shipping-options/:id | COVERED | same both-given ELSIF guard `19_options.sql:442-444` fires regardless of `creating` (also covers update); arm 379. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:1243 | C19: delete shipping option | POST+DELETE+GET /admin/shipping-options/:id | COVERED | Loaded `api_delete_shipping_options_one:563`; reachable `91_admin.sql:457` (380). | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/admin/shipping-option.spec.ts:1342 | C21: rules batch on nonexistent option | POST /admin/shipping-options/does-not-exist/rules/batch | COVERED | Loaded `shop.api_shippingrules_batch` (option-existence lock); reachable `91_admin.sql:429` (820). Prior `p14_read_checks.blood` phantom. | `no executed proof (suite not listed in upstream/confirmed.txt)` |

## Cluster D - Storefront shipping options listing (4 declarations)

Store route reachable via `native/sql/90_request.sql:108 'options_list'`; handler loaded in
`native/sql/67_delivery.sql`. `delivery_options:153-162` builds amount, `is_tax_inclusive`, `calculated_price`,
`insufficient_inventory` and region/item_total price rules; `options_list:449` enforces cart_id. No executed
proof (`store-shipping` not in `confirmed.txt`). Note: store routes do not admit `?fields=`
(`admin/admission.blood:79`), so field-selected variants of these requests 404 — recorded under the executed axis.

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/store/shipping-option.spec.ts:209 | D1: get shipping options for cart | GET /store/shipping-options?cart_id=... | COVERED | Loaded `67_delivery.sql:434 shop.options_list`→`delivery_options:137` (amount `:155`, `is_tax_inclusive` `:158`, `calculated_price` `:159`); reachable `90_request.sql:108`. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/store/shipping-option.spec.ts:280 | D2: prices based on cart total | GET /store/shipping-options?cart_id=... | COVERED | item_total / item_total_ne rule matching `delivery_options:190-192` via `shop.delivery_rule_matches`; arm 'options_list'. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/store/shipping-option.spec.ts:323 | D3: cart_id required | GET /store/shipping-options | COVERED | cart_id-required reject `options_list:449-450` (+ BC454 for keyed caller `:446`); arm 'options_list'. Prior `p14_sql_validate.sql` dead. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/store/shipping-option.spec.ts:680 | D4: insufficient_inventory flag | GET /store/shipping-options?cart_id=... | COVERED | `insufficient_inventory` via `shop.delivery_insufficient` `delivery_options:162`; arm 'options_list'. | `no executed proof (suite not listed in upstream/confirmed.txt)` |

## Cluster E - Storefront calculated shipping options (12 declarations)

Store routes reachable (`90_request.sql` 'options_list' :108, 'calculate' :109, 'delivery_add' :106); handlers
loaded. The covering suite `store-shipping-calculated` is unregistered and **1/8** (parent log
`/tmp/commerce-parity2.d0420b/postfix.log`): six cases blocked by store `?fields=` admission 404
(`admin/admission.blood:79`), one by `shipping_total` ignoring shipping-promotion netting. Each PARTIAL row
names its specific gap; the rows whose behaviour is simply absent are MISSING (nothing reachable implements
them — `calculate:492` even notes the provider data object is dropped, not forwarded).

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/store/shipping-option-calculated.spec.ts:268 | E1: calculated and flat rate listing | GET /store/shipping-options?cart_id=... | PARTIAL | Handler computes the shape (`delivery_options:159/163`, calculated options unpriced) but the suite's field-selected request 404s (store `?fields=` admission, `admin/admission.blood:79`). `no executed proof (suite not listed in upstream/confirmed.txt)` | Fix store field admission; then `calculated_price=null` on calculated options. |
| shipping-option/store/shipping-option-calculated.spec.ts:323 | E2: fetch pricing for calculated | POST /store/shipping-options/:id/calculate | PARTIAL | `calculate:481` returns a computed amount via `delivery_calculated_amount`; the provider formula differs from the Medusa test provider (1.5·qty·currency_rate). `no executed proof (suite not listed in upstream/confirmed.txt)` | Match the Medusa test-provider formula. |
| shipping-option/store/shipping-option-calculated.spec.ts:366 | E3: cart currency pass-through | POST /store/shipping-options/:id/calculate + POST /store/carts/:id/shipping-methods | PARTIAL | `calculate` uses `held.currency_code` (`delivery_options:181`) but the currency-rate multiplication is not applied. `no executed proof (suite not listed in upstream/confirmed.txt)` | Apply currency-rate multiplication (DKK 2×1.5=6). |
| shipping-option/store/shipping-option-calculated.spec.ts:418 | E4: add shipping method with calculated price | POST /store/carts/:id/shipping-methods | PARTIAL | `delivery_add` (`67_delivery.sql:382`) reachable via 'delivery_add' (`90_request.sql:106`); amount propagation to `shipping_total` unverified (netting defect). `no executed proof (suite not listed in upstream/confirmed.txt)` | Assert `shipping_total` = calculated amount incl promotion netting. |
| shipping-option/store/shipping-option-calculated.spec.ts:493 | E5: recompute promotion adjustments after shipping price change | POST /admin/promotions + POST /store/carts/:id/shipping-methods + POST /store/carts/:id/line-items | MISSING | No reachable handler recomputes promotion adjustments when a shipping price changes. | Implement promotion-adjustment recomputation on shipping-price change. |
| shipping-option/store/shipping-option-calculated.spec.ts:695 | E6: per-location item pricing for calculated options | POST /store/carts/:id/shipping-methods | PARTIAL | `delivery_options` prices from profile-wide cart items, not per stock location. `no executed proof (suite not listed in upstream/confirmed.txt)` | Scope pricing by each item's stock location. |
| shipping-option/store/shipping-option-calculated.spec.ts:752 | E7: per-location pricing when options added in one call | POST /store/carts/:id/shipping-methods | PARTIAL | Same profile-wide computation via `delivery_add`. `no executed proof (suite not listed in upstream/confirmed.txt)` | Per-location pricing for single-call multi-add. |
| shipping-option/store/shipping-option-calculated.spec.ts:796 | E8: calculate endpoint per-location pricing | POST /store/shipping-options/:id/calculate | PARTIAL | `calculate:481` prices via `cart_pricing_region`, not per location. `no executed proof (suite not listed in upstream/confirmed.txt)` | Add location-scoped pricing to `calculate`. |
| shipping-option/store/shipping-option-calculated.spec.ts:832 | E9: stock location without fulfillment sets | GET /store/shipping-options?cart_id=... | PARTIAL | `options_list` returns the option list but the `location` / `location.fulfillment_sets` projection is not emitted. `no executed proof (suite not listed in upstream/confirmed.txt)` | Emit `stock_location` without `location.fulfillment_sets`. |
| shipping-option/store/shipping-option-calculated.spec.ts:918 | E10: hook forwarding on calculate | POST /store/shipping-options/:id/calculate | MISSING | No provider-hook mechanism; `calculate:492` explicitly drops the provider data object rather than forwarding it. | Implement provider hook interface for calculated pricing. |
| shipping-option/store/shipping-option-calculated.spec.ts:940 | E11: hook forwarding on add method | POST /store/carts/:id/shipping-methods | MISSING | No hook mechanism on the add path (`delivery_add`). | Implement hook forwarding on add-method. |
| shipping-option/store/shipping-option-calculated.spec.ts:970 | E12: price untouched when hook returns nothing | POST /store/shipping-options/:id/calculate | MISSING | No hook contract; the undefined-result pass-through has no implementing code. | Implement hook contract with undefined-result pass-through. |

## Cluster F - Storefront shipping option translations (3 declarations)

Reachable via `options_list` (`90_request.sql:108`); translation is applied at read time in loaded source —
`options_list:460-464` wraps each option name with `shop.cart_translation(t, 'shipping_option', id, held.locale)`
(falling back to the untranslated name). `cart_translation` itself is loaded (`native/sql/19_cart_display.sql:1`).
No executed proof (`store-shipping-translation` not in `confirmed.txt`; lead blast-radius scored it 3/3).

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option/store/shipping-option-translation.spec.ts:219 | F1: translated name with cart locale | GET /store/shipping-options?cart_id=... | COVERED | `options_list:461-463` applies `shop.cart_translation(... held.locale)` per option; `19_cart_display.sql:1`. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/store/shipping-option-translation.spec.ts:255 | F2: translated name on locale switch | POST /store/carts/:id + GET /store/shipping-options | COVERED | `held.locale` is re-read each list call (`options_list:462`), so a locale change re-translates at read time. | `no executed proof (suite not listed in upstream/confirmed.txt)` |
| shipping-option/store/shipping-option-translation.spec.ts:306 | F3: original name when no translation | GET /store/shipping-options?cart_id=... | COVERED | `coalesce(cart_translation(...) ->> 'name', option->>'name')` fallback `options_list:461-463`. | `no executed proof (suite not listed in upstream/confirmed.txt)` |

## Cluster G - Shipping option types (4 declarations)

Handlers loaded (`native/admin/shipping/10_profiles.sql`) with arms 326/327. This is the only lane cluster whose
suite is registered AND has native executed proof: `shipping-option-type` is in `confirmed.txt` and passed
native **4/4** this session (Medusa reference leg errored, so parity-vs-reference is backed by `check.mjs`
source-pinning + registration rather than a completed reference run).

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-option-type/admin/shipping-option-type.spec.ts:47 | G1: list shipping option types | GET /admin/shipping-option-types | COVERED | Loaded `10_profiles.sql:176 shop.api_get_shipping_option_types`; reachable `91_admin.sql:443` (326). Executed proof: registered `shipping-option-type` suite, native 4/4 this session (`parity-run.log`). | -- |
| shipping-option-type/admin/shipping-option-type.spec.ts:73 | G2: free text search | GET /admin/shipping-option-types?q=st1 | COVERED | Same handler + arm 326; `q` filter; suite case "free text search" native PASS this session. | -- |
| shipping-option-type/admin/shipping-option-type.spec.ts:93 | G3: code filter | GET /admin/shipping-option-types?code=test1 | COVERED | Same handler + arm 326; `code` filter; suite case native PASS this session. | -- |
| shipping-option-type/admin/shipping-option-type.spec.ts:115 | G4: get shipping option type | GET /admin/shipping-option-types/:id | COVERED | Loaded `10_profiles.sql:226 shop.api_get_shipping_option_types_one`; reachable `91_admin.sql:444` (327); suite case native PASS this session. | -- |

## Cluster H - Shipping profiles lifecycle (1 declaration)

Handlers loaded with arms 192/193/194/417/418; suite `shipping-profile` is registered (`confirmed.txt`) so it
carries a different executed note than the generic no-proof phrase.

| Spec | Declaration | Method/Path | Native Status | Evidence | Still Required |
|------|-------------|-------------|---------------|----------|----------------|
| shipping-profile/admin/shipping-profile.spec.ts:19 | H1: full CRUD lifecycle | POST+GET+GET+POST+DELETE+GET /admin/shipping-profiles | PARTIAL | Loaded `10_profiles.sql:157/45/96/162/167 shop.api_profiles_create/list/get/post_shipping_profiles_one/delete_shipping_profiles_one`; reachable `91_admin.sql:397/395/396/462/463` (194/192/193/417/418). Suite registered, but the executed run FAILED: create OK then native `GET /admin/shipping-profiles` returned **503** (reference create 400) — `/tmp/commerce-parity2.d0420b/p14/parity-run.log`. | Named gap: the profiles list route returned 503 on native; fix it and re-run the registered suite green. |

## Summary

| Status | Count | Declarations |
|--------|-------|--------------|
| COVERED | 60 | A1-A7, B1-B22, C1-C19, C21, D1-D4, F1-F3, G1-G4 |
| PARTIAL | 9 | E1, E2, E3, E4, E6, E7, E8, E9, H1 |
| MISSING | 4 | E5, E10, E11, E12 |
| **Total** | **73** | |

A6/A7 moved MISSING → COVERED after finding the RBAC enforcement is live and generic (see audit note): the
gate rewrites `shop.admin_request` itself, so it is not a `.blood`-only check and covers every admin arm.

### Executed-proof backlog (live handler, no passing registered-suite proof): 65 rows

**65 rows have a live loaded handler + reachable entry but no executed *passing* proof** (60 COVERED + 9 PARTIAL
carry a live handler; only `G1-G4` have executed passing proof → 69 − 4 = 65). Registered-suite proof is checked
**per row** against each suite's `ranges.json` for the specific upstream spec line, giving three distinct states:

| State | Count | Rows | Fix needed |
|-------|-------|------|-----------|
| Not registered (parity suite authored, not in `confirmed.txt`) | **42** | A1-A7, C1-C19+C21, D1-D4, E1-E4+E6-E9, F1-F3 | Register the authored suite (fulfillment-sets, rbac-admin-writes, shipping-option, store-shipping, store-shipping-calculated, store-shipping-translation) after a passing run |
| Registered but line outside `ranges.json` | **0** | — | none in this lane (both registered suites cover their declared lines) |
| No parity suite authored for the spec | **22** | B1-B22 (stock-location / fulfillment-provider) | Author a suite + ranges before it can be registered |
| Registered, in-range, but run FAILED | 1 | H1 (`shipping-profile`, registered + range 19-111, but native 503 on list) | Fix the 503 route, then re-run green |

42 + 0 + 22 + 1 = 65. The 4 MISSING rows (E5, E10, E11, E12) also lack proof but are blocked on **implementation**,
not registration (their suite `store-shipping-calculated` is authored-but-unregistered, yet nothing reachable
implements the contract). Every demotion/annotation keeps the real handler + dispatch-arm citation; the phantom
`p14_*_checks.blood` / dead `p14_sql_validate.sql` citations were void and replaced. Every `file:line` kept in
this ledger was re-checked to fall inside its named `CREATE FUNCTION shop.<name>` body (function boundaries
grep-verified against `18_sets.sql`, `11_layouts.sql`, `locations.sql`, `19_options.sql`, `10_profiles.sql`,
`67_delivery.sql`, `19_cart_display.sql`); the two off-function sub-line drifts found (`19_options.sql`
with_deleted and the metadata field set) were re-attributed to `shipping_option_query` / `shipping_option_document`.
