# P06 Upstream Contracts — Search engine, ingestion, hydration, fallback, index admin

Ground truth: Medusa 2.25.6 (`/tmp/medusa-ref`).
Specs: `integration-tests/http/__tests__/search/{search,store-search,ingestion,hydration,search-fallback,search-rbac}.spec.ts`,
`integration-tests/http/__tests__/index/index.spec.ts`.
Handlers: `packages/medusa/src/api/admin/search`, `admin/search-indexes`, `store/search`, `admin/index`.

Declaration count: **68 test declarations** (24 + 16 + 3 + 3 + 6 + 9 + 7; the `it.each` in
search-rbac carries 3 cases → 70 effective cases). The lane note's "roughly 130" is not
reproduced by the checked-out specs; 68 declarations is the measured number.

## Route surface (from handlers)

| Method + path | Auth / guard (middlewares.ts) | Validator | Handler contract |
| --- | --- | --- | --- |
| GET `/admin/search` | `authenticate("user", ["session","bearer","api-key"])`, `validateAndTransformQuery` (isList, defaultLimit 20). No static `authorize`; per-entity read filtering at request time via `filterReadableEntities`. | `AdminGetSearchParams` (strict): `q?`, `entity?` (string or `entity[]`; comma-split + trim), `limit` int 1..100, `offset` int ≥0. No `fields`, no `filters`. | 200 `{results:[{entity,data,count,offset,limit}]}`. Engine path for indexed entities (`query.search`, `match_strategy:"last"` when `q`), graph fallback for the rest; caller order preserved; unreadable entities silently dropped (never 403 here). Search Module absent → all graph fallback over `DEFAULT_ADMIN_SEARCH_ENTITY_NAMES` when no entity requested. Unknown/unsearchable entity (not an index name and not in `ADMIN_SEARCH_ENTITIES`) → 404 with the name in the message. |
| GET `/admin/search-indexes` | user auth + `authorize(search_index:read)` | — | 200 `{search_indexes, enabled:true}` from `listIndexes()`; module not registered → `{search_indexes:[], enabled:false}`. |
| POST `/admin/search-indexes/:id/reindex` | user auth + `authorize(search_index_sync:create)` + body validate | `AdminReindexSearchIndex` (strict): `since?` ISO datetime w/ offset, `filters?` record, `strategy?` `"swap"\|"in_place"` | 202 `{job_id:<workflow transaction id>, indexes:[id]}`; reindex runs in background. Unregistered index → 404 message contains id. |
| DELETE `/admin/search-indexes/:id` | user auth + `authorize(search_index:delete)` | — | 200 `{id, object:"search_index", deleted:true, deleted_versions:N}` via `deleteSearchIndexWorkflow`. Unregistered → 404. |
| POST `/store/search` | `authenticate("customer", ["session","bearer"], {allowUnauthenticated:true})` + publishable key + body validate | `StoreSearch` (strict union): `{queries:[StoreSearchQuery…1..20]}` or one `StoreSearchQuery {entity, fields?, filters?, pagination?{skip,take≤100,order,cursor}, search_options?}`. Operators `$eq $ne $in $nin $lt $lte $gt $gte $exists $contains $overlaps $prefix $like`; `$and/$or/$not` nesting; options `attributes_to_search_on, match_strategy(all\|any\|last), typo_tolerance, facets(value/range/stats), disjunctive_facets, highlight, distinct, min_score, include_score, locales, vector, count`; **no `provider_options`**; order direction upper-cased by preprocess then enum ASC/DESC. | 200 `{results:[search_result…]}` one per query in order. Module missing → 405 "The Search Module is not installed…". Entity not opted in via `configureStoreSearch`, or not registered → 404 `No search index named "<e>"` (same message either way — never leaks what the store holds). `fields` not in `listRetrievableFields(entity)` → 400 `Search index "<e>" can't return the fields: <csv>`. Product indexes get hard filters merged (AND via `$and`, `q` hoisted): `status=published` + `sales_channel_ids=req.publishable_key_context.sales_channel_ids` (empty channels → 400 "Publishable key needs to have a sales channel configured"), only when those fields are declared `filterable`. No graph hydration: hits carry exactly index fields. |
| GET `/admin/index/details` (deprecated Index Module, flag `ENABLE_INDEX_MODULE`) | user auth + `isIndexEnabledMiddleware` (404 when module/flag off) | — | 200 `{metadata:[{id, entity, status:pending\|processing\|done, fields, updated_at, last_synced_key}]}`. |
| POST `/admin/index/sync` | user auth + `authorize(index_engine:update)` + enabled check + body validate | `AdminIndexSyncPayload` (not strict — extra keys tolerated, but `strategy` must be enum): `{strategy?: "full"\|"reset"}` | 200 empty body (`sendStatus`); invalid strategy → 400. `full`/`reset` re-sync from source; status observable on next `/admin/index/details`. |

Fallback entity registry (`admin/search/search-entities.ts`): `order` (fields id/display_id/email, filter `is_draft_order:false`, `q` strips leading `#`), `product` (id,title,thumbnail), `product_variant`, `product_category`, `product_collection`, `customer`, `customer_group`, `inventory_item`, `promotion`, `campaign`, `price_list`, `user`, `region`, `tax_region`, `return_reason`, `sales_channel`, `product_type`, `product_tag`, `stock_location`, `shipping_profile`, `publishable_api_key`/`secret_api_key` (graphEntity `api_key`, type filter). `resolveSearchEntity`: index name → its `entity`; else config `graphEntity` → `name` → raw.

---

## Cluster A — Admin search over the engine (GET /admin/search) — `search.spec.ts`

Seed: 2 products (Zephyr Shirt, Aurora Shoe), 2 customers (zephyr.tester@…, aurora.buyer@…), indexes `product` (fields handle,id,sales_channel_ids,status,title), `customer` (email,first_name,id,last_name), `customer_directory`, then `searchModule.reindex()`.

| # | Spec:line | Declaration | Method/path + request | Asserted contract |
| --- | --- | --- | --- | --- |
| A1 | search.spec.ts:123 | searches every indexed entity and groups the results | GET `/admin/search?q=zephyr` | 200; groups = [customer, customer_directory, product] (sorted); product group data contains title/handle/status of Zephyr Shirt; customer group contains email/first_name |
| A2 | :149 | empty group kept, not dropped | GET `?q=shoe` | 200; product hit Aurora Shoe; customer group `{entity:customer,data:[],count:0}` present |
| A3 | :161 | prefix match on last term | GET `?q=zep`, `?q=zephyr sh` | 200; both find Zephyr Shirt (match_strategy "last") |
| A4 | :178 | restrict to requested entity | GET `?q=zephyr&entity=product` | 200; 1 group `{entity:product,offset:0,limit:20}` |
| A5 | :191 | comma-separated entities keep request order | GET `?entity=customer,product` | 200; groups exactly [customer, product] |
| A6 | :204 | no `q` returns every doc of entity | GET `?entity=product` | 200; data length 2, count 2 |
| A7 | :215 | per-entity pagination | GET `?entity=product,customer&limit=1` then `&offset=1` | 200; each group `{limit:1,offset:0,count:2}` one hit; offset=1 group differs by id from offset=0 |
| A8 | :247 | documents expose exactly index fields | GET `?entity=product&q=zephyr` | hit keys sorted == [handle,id,sales_channel_ids,status,title] |
| A9 | :258 | unindexed-but-registered entity queries DB | GET `?entity=region` | 200; `[{entity:region,data:[],count:0}]` |
| A10 | :270 | mixed engine + DB in one call | GET `?q=zephyr&entity=product,region` | 200; order [product, region]; product keys are index fields (not graph id/thumbnail/title); region empty group |
| A11 | :296 | entity neither indexed nor in fallback registry | GET `?entity=nope` | 404, message contains "nope" |
| A12 | :305 | unknown query param rejected (strict validator) | GET `?q=zephyr&fields=id` | 400 |
| A13 | :313 | requires auth | GET no headers | 401 |

## Cluster B — Index admin (GET /admin/search-indexes, POST …/reindex, DELETE /:id) — `search.spec.ts`

| # | Spec:line | Declaration | Method/path + request | Asserted contract |
| --- | --- | --- | --- | --- |
| B1 | :321 | lists indexes with fields + status | GET `/admin/search-indexes` | 200; `enabled:true`; names [customer, customer_directory, product]; product `{name,entity:product,status:"ready",last_synced_at:string}`, field names [handle,id,sales_channel_ids,status,title], title field `{type:"text",searchable:true,sortable:true}`; customer status ready, fields [email,first_name,id,last_name] |
| B2 | :364 | requires auth | GET unauth | 401 |
| B3 | :372 | reindex single index from seed | POST `/admin/search-indexes/product/reindex` `{}` | **202** `{job_id:string, indexes:["product"]}`; poll GET list until `status==="ready"` (≤10s); search still finds Zephyr Shirt |
| B4 | :399 | `since` must be a date | POST body `{since:"yesterday"}` | 400 |
| B5 | :411 | unknown body field rejected | POST body `{nope:true}` | 400 |
| B6 | :423 | reindex unregistered index | POST `/admin/search-indexes/nope/reindex` `{}` | 404, message contains "nope" |
| B7 | :436 | delete unregistered index | DELETE `/admin/search-indexes/nope` | 404, message contains "nope" |
| B8 | :445 | delete requires auth | DELETE `/admin/search-indexes/customer` unauth | 401 |
| B9 | :453 | delete drops every version + rows | DELETE `/admin/search-indexes/customer` | 200 `{id:"customer",object:"search_index",deleted:true,deleted_versions:N}` with N>1. DB invariant (soft-deleted included): `select count` over `search_index` (name=), `search_index_version` join, `search_index_sync` join → all 0. Index still *listed* (definition from code) with `status:"pending"`; `createIndexMigrationPlan()` action `create` version **1** (numbering restarts); product plan `noop` and product rows untouched |
| B10 | :495 | delete is idempotent no-op | DELETE customer twice | 200 `{…,deleted:true,deleted_versions:0}` |
| B11 | :512 | rebuild after migration | module: createIndexMigrationPlan → executeIndexMigrationPlan → `reindex({index:"customer"})`, then GET search | list ready; `/admin/search?q=zephyr&entity=customer` returns zephyr.tester@example.com |

## Cluster C — Store search (POST /store/search) — `store-search.spec.ts`

App opts in `product` only via `configureStoreSearch`. Seed: Zephyr Shirt (published, in "Web" SC, price 20 usd variant), Aurora Shoe (published, Web), Zephyr Draft (draft, Web), Zephyr Elsewhere (published, only in "Retail" SC); publishable key bound to Web; customer Wilhelmina (admin index exists, store not opted in).

| # | Spec:line | Declaration | Request body | Asserted contract |
| --- | --- | --- | --- | --- |
| C1 | :145 | batch: one result per query, in order | `{queries:[{entity:product,filters:{handle:zephyr-shirt}},{…,aurora-shoe}]}` | 200; `results[0].hits[0] = {id, document:{id,title,handle,…}}`; `results[0].metadata` ⊇ `{skip:0,take:20}` |
| C2 | :173 | single query outside batch | `{entity:product,filters:{handle}}` | 200; 1 result with hit |
| C3 | :186 | registered index not opted into store | `{queries:[{entity:customer}]}` | 404 message exactly `No search index named "customer"` (admin search proves it exists) |
| C4 | :205 | unregistered index | `{queries:[{entity:nope}]}` | 404 `No search index named "nope"` |
| C5 | :216 | endpoint forces published status | `{queries:[{entity:product,filters:{q:zephyr}}]}` | 200; only Zephyr Shirt (draft out on status, elsewhere out on channel) |
| C6 | :228 | scoped to key's sales channels | filters `{handle:zephyr-elsewhere}` | 200; `hits:[]` |
| C7 | :240 | caller cannot widen | filters `{status:draft}` and `{sales_channel_ids:<other SC>}` | 200; both `hits:[]` (AND merge) |
| C8 | :256 | document keys == retrievable fields | filters handle | 200; `keys(hit.document).sort()` == `searchModule.listRetrievableFields("product").sort()`; document exactly `{id,title,handle,status,sales_channel_ids:[webId]}` |
| C9 | :275 | `fields` narrows hits | `fields:["id","title"]` | 200; document exactly `{id,title}` |
| C10 | :293 | rejects non-retrievable fields | `fields:["id","description","variants.*"]`; single form `fields:["variants.sku"]` | 400 message `Search index "product" can't return the fields: description, variants.*`; single also 400 |
| C11 | :318 | filters on index fields | filters `{handle:aurora-shoe}` | 200; hit Aurora Shoe |
| C12 | :329 | sort + paginate | `pagination:{take:1,order:{title:"ASC"}}` then `skip:1` | 200; first hit Aurora Shoe, `metadata.take:1`; second Zephyr Shirt, `metadata.skip:1` |
| C13 | :363 | lower-case order direction accepted | single `{pagination:{order:{title:"desc"}}}` | 200; titles [Zephyr Shirt, Aurora Shoe] |
| C14 | :375 | unknown order direction | `order:{title:"up"}` | 400 |
| C15 | :384 | facets via search_options | `search_options:{facets:[{field:status,type:value}]}` | 200; `results[0].facets.status = {type:"value",values:[{value:"published",count:2}]}` |
| C16 | :401 | `provider_options` not allowed | `search_options:{provider_options:{"search-medusa":{}}}` | 400 |

## Cluster D — Ingestion subscriber (event-driven, observable via admin API) — `ingestion.spec.ts`

| # | Spec:line | Declaration | Flow | Asserted invariant |
| --- | --- | --- | --- | --- |
| D1 | :40 | create indexes without reindex | POST `/admin/products` {title,handle,status:"published",options} → await `PRODUCT_CREATED` subscriber | `searchModule.search({entity:product,filters:{q:"zephyr"}})` hits exactly the created product with id/title/handle/status; document built by `consume` via `query.graph` (event carries only id) |
| D2 | :80 | update reindexes | create Aurora Shoe, POST `/admin/products/:id` `{title:"Aurora Trail Shoe"}` → await `PRODUCT_UPDATED` | titles("aurora") == ["Aurora Trail Shoe"] (single doc, no stale copy) |
| D3 | :107 | delete removes | create Ephemeral Cap, DELETE `/admin/products/:id` → await `PRODUCT_DELETED` | titles("ephemeral") == [] |

## Cluster E — Hydration (`query.search` module behavior, exercised in the example through admin search fields) — `hydration.spec.ts`

| # | Spec:line | Declaration | Input | Asserted invariant |
| --- | --- | --- | --- | --- |
| E1 | :78 | hydrates fields/relations absent from index | fields [id,title,handle,description,variants.*], filters q+status | data[0] carries description and both variant SKUs merged from `query.graph` |
| E2 | :100 | engine ordering kept while hydrating | order title DESC | titles [Zephyr Shirt, Aurora Shoe] and descriptions aligned by position |
| E3 | :118 | no hydration when all fields retrievable | fields [id,title,handle] | document untouched; no `description` property present |

## Cluster F — Graph fallback (Search Module off / unindexed entities, GET /admin/search) — `search-fallback.spec.ts`

Seed: regions Zephyr North (usd,nz), Zephyr South (eur,is), Aurora (gbp,gb).

| # | Spec:line | Declaration | Request | Asserted contract |
| --- | --- | --- | --- | --- |
| F1 | :55 | unindexed entities grouped | `?q=zephyr&entity=region,return_reason` | 200; groups [region, return_reason]; region data has Zephyr North+South only (length 2); return_reason `{data:[],count:0}` |
| F2 | :83 | empty group kept | `?q=aurora&entity=region,return_reason` | 200; region [Aurora]; return_reason empty group kept |
| F3 | :102 | restrict entity | `?q=zephyr&entity=region` | 200; 1 group `{entity:region,offset:0,limit:20}` |
| F4 | :115 | per-group pagination | `?q=zephyr&entity=region&limit=1`, `&offset=1` | 200; `{limit:1,offset:0,count:2}`; page 2 offset 1, different id |
| F5 | :138 | unknown entity | `?entity=nope` | 404, message contains "nope" |
| F6 | :147 | auth | no headers | 401 |

## Cluster G — RBAC (ENABLE_RBAC_MODULE=true) — `search-rbac.spec.ts`

Roles: per-entity readers (product, customer, price_list, api_key), search-index-manager (`search_index:read+delete`, `search_index_sync:create`), search-index-updater (`search_index:update` only), no-roles user.

| # | Spec:line | Declaration | Request | Asserted contract |
| --- | --- | --- | --- | --- |
| G1 | :144 | groups limited to readable indexed entities | product reader GET `/admin/search?q=anything` | 200; entities == ["product"] (customer/customer_directory dropped) |
| G2 | :150 | index checked by entity not name | `?q=anything&entity[]=customer_directory` | customer reader → ["customer_directory"]; product reader → [] |
| G3 | :159 | requested-but-unreadable dropped (indexed or not) | `entity[]=order&customer&product&price_list` as product reader | ["product"] |
| G4 | :168 | graph-fallback entities kept when readable | same query as price_list reader | ["price_list"] |
| G5 | :177 | super admin gets every group | same query, adminHeaders | ["order","customer","product","price_list"] in request order |
| G6 | :186 | no-roles actor: 200 with empty results, **not 403** | `?q=anything` and with entity list | `results: []` both |
| G7 | :198 | api-key entities checked against `api_key` policy | `entity[]=publishable_api_key&secret_api_key&product` as api_key reader → ["publishable_api_key","secret_api_key"]; as product reader → ["product"] |
| G8 | :229 | index-manager role passes policies | GET list / POST reindex nope / DELETE nope | **200, 404, 404** (passes authz; 404 because index not registered) |
| G9 | :236 | `it.each` 403 to under-privileged actors (3 cases: product reader, search_index:update-only, no roles) | same triple | **403, 403, 403** for list, reindex, delete |

## Cluster H — Index Module admin (deprecated flag `index`) — `index/index.spec.ts`

| # | Spec:line | Declaration | Request | Asserted contract |
| --- | --- | --- | --- | --- |
| H1 | :37 | details with metadata (after 3s settle) | GET `/admin/index/details` | 200; `metadata.length === 7` for entities [Product, ProductVariant, LinkProductVariantPriceSet, Price, SalesChannel, LinkProductSalesChannel, PriceSet]; each `{id:string, entity, status:/pending\|processing\|done/, fields:Array, updated_at:string, last_synced_key present}`; Product fields ⊇ [id,title,handle,status]; ProductVariant ⊇ [id,product_id,sku] |
| H2 | :89 | sync default strategy | POST `/admin/index/sync` `{}` | 200 |
| H3 | :99 | sync full | `{strategy:"full"}` | 200 |
| H4 | :109 | sync reset | `{strategy:"reset"}` | 200 |
| H5 | :119 | invalid strategy rejected | `{strategy:"invalid"}` | 400 |
| H6 | :127 | sync reflects in metadata status | TRUNCATE `index_data,index_relation,index_metadata,index_sync`; concurrent POST sync(full) + GET details | both 200; some metadata `status==="pending"` |
| H7 | :153 | reset clears data | truncate; POST `{strategy:"reset"}`; GET details | both 200; every metadata entry status in [pending, processing] |

DB invariants: `index_data`, `index_relation`, `index_metadata`, `index_sync` are the module's tables; truncating them and syncing rebuilds `index_metadata` rows per linked entity.

---

## Response-shape notes

- **GET /admin/search** — `{ results: SearchGroup[] }`, `SearchGroup = { entity, data: object[], count: number, offset: number, limit: number }`. Empty groups are kept; groups follow caller entity order (or index registration order when unspecified). Default `limit` 20, max 100. `data` objects: engine path → exactly the index's declared fields; fallback path → the registry's fixed field set per entity (e.g. order → id/display_id/email, product → id/title/thumbnail).
- **GET /admin/search-indexes** — `{ search_indexes: Index[], enabled: boolean }`; Index = `{ name, entity, status: "pending"|"ready", fields: [{ name, type: "text"|…, searchable, sortable, filterable }], last_synced_at: string|null }`. Deleting does not remove the entry; it flips to `status:"pending"`.
- **POST …/reindex** — 202 `{ job_id, indexes }`. Asynchronous: callers poll `/admin/search-indexes` for `status:"ready"`.
- **DELETE /admin/search-indexes/:id** — 200 `{ id, object: "search_index", deleted: true, deleted_versions }`.
- **POST /store/search** — 200 `{ results: SearchResult[] }` aligned 1:1 with posted queries; `SearchResult = { hits: [{ id, document, score?, highlights? }], metadata: { count, skip, take }, facets? }`. Documents are index fields only — no hydration.
- **Errors** — 401 unauthenticated admin/store-admin ops; 400 zod strict-validator failures (unknown param/body field, bad date, bad order direction, non-retrievable fields, unknown search option, invalid index sync strategy); 404 unknown index/entity (`message` contains the name; store search uses exact `No search index named "<entity>"`); 403 only on static `authorize` routes (search-indexes, index/sync), never on GET /admin/search per-entity filtering; 405 when Search Module missing on /store/search; 404 on /admin/index/* when flag/module off.
- **Status codes that must not drift** — 202 (reindex), 200 empty-group semantics, 403-vs-200-empty RBAC split, exact store 404 message.
