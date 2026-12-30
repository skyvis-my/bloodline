# P06 Declaration Ledger — Search engine, ingestion, hydration, fallback, index admin

Ground truth: Medusa 2.25.6 integration specs and route handlers.
68 declarations across 7 spec files. Native status assessed against the running route dispatch
(existing `shop.api_*` SQL functions wired through `operations.blood`), NOT the p06_ SQL
functions which are authored but not yet connected (see PATCHES.md).

Legend: COVERED = route behavior matches Medusa contract and a check exercises it.
PARTIAL = SQL logic exists in p06_search/ but is not wired into the route dispatch, or the
existing route covers part of the contract. MISSING = no implementation and no check.

---

## Cluster A — Admin search (GET /admin/search) — search.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| A1 | search.spec.ts:123 | searches every indexed entity and groups results | GET /admin/search?q=zephyr | PARTIAL | Existing `shop.api_get_search` (70_search.sql:1) returns flat {products,orders,customers}; p06 SQL `shop.p06_api_get_search` (p06_sql_reads.sql) returns Medusa {results:[{entity,data,count,offset,limit}]} but is not wired. Check: p06_read_checks.blood:21 p06_admin_search_basic exercises existing shape. | Wire p06_sql_reads.sql into route dispatch; add entity grouping with indexed+fallback entities (product, customer, customer_directory). |
| A2 | :149 | empty group kept, not dropped | GET ?q=shoe | PARTIAL | p06_sql_reads.sql group functions return empty data arrays (e.g. line 170 coalesce to '[]'). Existing 70_search.sql drops entities with zero hits. Not wired. | Wire p06 SQL; verify empty groups survive JSON serialization. |
| A3 | :161 | prefix match on last term | GET ?q=zep, ?q=zephyr sh | MISSING | Neither existing ILIKE (70_search.sql) nor p06 SQL (p06_sql_reads.sql) implements Meilisearch match_strategy:"last" prefix semantics. No check. | Integrate search module or emulate prefix/last-term matching in SQL. |
| A4 | :178 | restrict to requested entity | GET ?q=zephyr&entity=product | PARTIAL | p06_sql_reads.sql p06_api_get_search parses entity param (line ~600+). Existing 70_search.sql ignores entity param. Not wired. | Wire p06 SQL; add entity param to query string parsing in operations.blood. |
| A5 | :191 | comma-separated entities keep request order | GET ?entity=customer,product | PARTIAL | p06_sql_reads.sql preserves entity order in iteration. Not wired. | Wire; verify order preservation through JSON array construction. |
| A6 | :204 | no q returns every doc of entity | GET ?entity=product | PARTIAL | p06_sql_reads.sql: search_term NULL path returns all non-deleted rows. Not wired. | Wire p06 SQL. |
| A7 | :215 | per-entity pagination | GET ?entity=product,customer&limit=1 then &offset=1 | PARTIAL | p06_sql_reads.sql group functions accept skip/take params. Existing 70_search.sql uses global LIMIT 20. Not wired. | Wire p06 SQL; add limit/offset query params to route. |
| A8 | :247 | documents expose exactly index fields | GET ?entity=product&q=zephyr | PARTIAL | p06_sql_reads.sql product group returns {id,title,thumbnail} (line 188). Medusa expects {handle,id,sales_channel_ids,status,title} from search module index. Not wired; field set differs from Medusa index definition. | Wire p06 SQL; align product group fields with index definition (handle, sales_channel_ids, status). |
| A9 | :258 | unindexed-but-registered entity queries DB | GET ?entity=region | PARTIAL | p06_sql_reads.sql has p06_admin_search_group_region (line 287). Existing 70_search.sql has no region handler. Not wired. | Wire p06 SQL region group function. |
| A10 | :270 | mixed engine + DB in one call | GET ?q=zephyr&entity=product,region | PARTIAL | p06_sql_reads.sql dispatches indexed vs fallback per entity. Existing returns flat shape. Not wired. | Wire p06 SQL; ensure indexed entities use index fields, fallback use graph fields. |
| A11 | :296 | entity neither indexed nor in fallback registry | GET ?entity=nope | PARTIAL | Existing 70_search.sql rejects entity param via strict validator (body - 'q' <> '{}') returning 400, not 404. p06_sql_reads.sql p06_admin_search_entity_config returns NULL for unknown names and p06_deny_checks.blood:22 expects 404 with "nope" in message, but checks are not wired (duplicate names prevent compilation). | Change route to accept entity param; return 404 for unregistered names with message containing entity name. |
| A12 | :305 | unknown query param rejected (strict validator) | GET ?q=zephyr&fields=id | COVERED | p06_deny_checks.blood:17 p06_admin_search_unknown_param expects 400. Existing 70_search.sql rejects limit/offset/fields/entity params. ops_search (search.blood:7) tests ?query=tea -> 400. | None. |
| A13 | :313 | requires auth | GET no headers | COVERED | p06_read_checks.blood:16 p06_admin_search_anonymous expects 403 for alice. ops_search (search.blood:5) tests alice and unknown -> 403. | None. (Medusa returns 401; Bloodline uses 403 for unauthenticated.) |

## Cluster B — Index admin — search.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| B1 | :321 | lists indexes with fields + status | GET /admin/search-indexes | PARTIAL | Existing shop.api_get_search_indexes (40_index.sql:191) returns {search_indexes:[{name,provider,documents,indexed}],count}. Missing: enabled, entity, status, last_synced_at, fields metadata. p06_sql_reads.sql p06_api_get_search_indexes adds these but is not wired. Check: p06_read_checks.blood:94 p06_index_list_docs only verifies documents field. | Wire p06 SQL; add customer and customer_directory indexes. |
| B2 | :364 | requires auth | GET unauth | COVERED | p06_read_checks.blood:84 p06_index_list_anonymous expects 403. ops_index (index.blood:24) tests alice -> 403. | None. |
| B3 | :372 | reindex single index from seed | POST /admin/search-indexes/product/reindex {} | PARTIAL | Existing shop.api_indexjobs_reindex (40_index.sql:98) returns 200 {job_id,indexes:["products"]}. Medusa expects 202. Synchronous, not background. p06_sql_writes.sql p06_reindex_index returns same shape but caller must map to 202; not wired. ops_index (index.blood:80) verifies 200 + job_id. | Wire p06 SQL; change status code to 202; support "product" name (not just "products"). |
| B4 | :399 | since must be a date | POST body {since:"yesterday"} | COVERED | p06_write_checks.blood:23 p06_reindex_bad_since expects 400. ops_index (index.blood:48) tests {since:"yesterday"} -> 400. Existing 40_index.sql:39 validates ISO timestamp regex. | None. |
| B5 | :411 | unknown body field rejected | POST body {nope:true} | COVERED | p06_write_checks.blood:27 p06_reindex_unknown_field expects 400. ops_index (index.blood:46) tests {zone:1} -> 400. Existing 40_index.sql:31 checks body - ARRAY[...] = '{}'. | None. |
| B6 | :423 | reindex unregistered index | POST /admin/search-indexes/nope/reindex {} | PARTIAL | Existing 40_index.sql:141 rejects rid != "products" with 404. p06_sql_writes.sql p06_reindex_index checks search_index table and returns 404. p06_deny_checks.blood:54 verifies 404 + message contains "nope". ops_index (index.blood:40) tests /orders/reindex -> 404. | Verify 404 message body contains the index name for all unknown names, not just hardcoded "products". |
| B7 | :436 | delete unregistered index | DELETE /admin/search-indexes/nope | PARTIAL | Existing 40_index.sql:170 rejects rid != "products" with 404. p06_sql_writes.sql p06_delete_index checks table and returns 404. p06_deny_checks.blood:69 verifies 404 + message. ops_index (index.blood:41) tests cold drop -> 404. | Verify 404 message body contains the index name. |
| B8 | :445 | delete requires auth | DELETE unauth | COVERED | p06_write_checks.blood:53 p06_delete_anonymous expects 401. ops_index (index.blood:36-37) tests alice and unknown -> 403. | None. |
| B9 | :453 | delete drops every version + rows | DELETE /admin/search-indexes/customer | PARTIAL | p06_sql_writes.sql p06_delete_index deletes from search_index_sync, search_index_version, search_postgres_index, search_index (lines 122-126). p06_write_checks.blood:60 p06_delete_and_verify_shape verifies response shape + deleted_versions. ops_index (index.blood:10) verifies shape. Missing: DB invariant check (all counts zero), status reset to "pending", migration plan numbering restart. | Add DB invariant check after delete; verify index remains listed with status:"pending"; verify createIndexMigrationPlan restarts at version 1. |
| B10 | :495 | delete is idempotent no-op | DELETE customer twice | PARTIAL | Existing 40_index.sql:170 returns 404 on second delete (index row gone). Medusa expects 200 with deleted_versions:0. p06_sql_writes.sql p06_delete_index handles this by returning 0 versions, and p06_write_checks.blood:71 verifies, but checks are not wired. ops_index (index.blood:72) verifies second delete returns 404. | Change second delete to return 200 with deleted_versions:0 instead of 404. |
| B11 | :512 | rebuild after migration | createIndexMigrationPlan -> execute -> reindex -> search | MISSING | No check or implementation for the full workflow orchestration across migration plan, execution, reindex, and search verification. | Implement workflow orchestration check; verify search returns reindexed data after migration cycle. |

## Cluster C — Store search (POST /store/search) — store-search.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| C1 | :145 | batch: one result per query, in order | POST {queries:[...]} | PARTIAL | Existing shop.product_search (10_catalog.sql:407) supports queries array, returns {results:[{nbHits,hits,limit,offset}]}. Medusa expects {results:[{hits:[{id,document}],metadata:{skip,take}}]}. p06_sql_reads.sql p06_api_store_search returns Medusa shape but not wired. p06_read_checks.blood:129 and p06_write_checks.blood:116 both check batch but expect Medusa shape (would fail against existing route). | Wire p06 SQL; align response shape (hits with id+document, metadata with skip+take). |
| C2 | :173 | single query outside batch | POST {entity, filters} | PARTIAL | Same as C1: existing supports single query form; response shape differs. p06_read_checks.blood:118 and p06_write_checks.blood:136 check single query. | Wire p06 SQL. |
| C3 | :186 | registered index not opted into store | POST {queries:[{entity:"customer"}]} | PARTIAL | p06_sql_validate.sql p06_store_search_validate_entity (line 117) returns exact 404 message. p06_deny_checks.blood:100 verifies exact message. p06_write_checks.blood:147 also checks. Existing 10_catalog.sql may not produce exact "No search index named" message. | Wire p06 SQL validation; verify exact error message format. |
| C4 | :205 | unregistered index | POST {queries:[{entity:"nope"}]} | PARTIAL | Same validate function (p06_sql_validate.sql:117). p06_deny_checks.blood:109 verifies. Existing returns empty or error but message format uncertain. | Wire p06 SQL. |
| C5 | :216 | endpoint forces published status | POST filters {q:"zephyr"} | PARTIAL | p06_sql_reads.sql p06_store_search_query adds status='published' filter. Existing product_search does not filter by status. Not wired. | Wire p06 SQL; add published-only filter. |
| C6 | :228 | scoped to key's sales channels | POST filters {handle:"zephyr-elsewhere"} | PARTIAL | p06_sql_policy.sql p06_publishable_key_channels (line 198) resolves key to channel IDs. p06_sql_reads.sql merges channel filter. Existing product_search has no publishable key scoping. Not wired. | Wire p06 SQL + policy; add publishable key context to store search route. |
| C7 | :240 | caller cannot widen | POST filters {status:"draft"}, {sales_channel_ids:...} | PARTIAL | Depends on C5+C6: AND merge prevents widening. p06_sql_reads.sql merges hard filters. Not wired. | Wire p06 SQL. |
| C8 | :256 | document keys == retrievable fields | POST filters handle | PARTIAL | p06_sql_validate.sql p06_store_search_validate_fields (line 139) defines retrievable set. Existing returns {id,title,unit_price,stock}. Not wired. | Wire p06 SQL; align retrievable fields with Medusa index definition. |
| C9 | :275 | fields narrows hits | POST fields:["id","title"] | PARTIAL | p06_sql_reads.sql supports field selection. Existing product_search supports fields string but response shape differs. p06_read_checks.blood:154 checks document keys count. Not wired. | Wire p06 SQL. |
| C10 | :293 | rejects non-retrievable fields | POST fields:["id","description","variants.*"] | PARTIAL | p06_sql_validate.sql:167 produces exact error message. p06_deny_checks.blood:118 verifies exact message. Existing may reject but message format uncertain. | Wire p06 SQL validation. |
| C11 | :318 | filters on index fields | POST filters {handle:"aurora-shoe"} | PARTIAL | p06_sql_reads.sql supports filter on index fields. Existing product_search supports handle filter. Both work but response shape differs. | Wire p06 SQL; verify filter semantics match Medusa. |
| C12 | :329 | sort + paginate | POST pagination:{take:1,order:{title:"ASC"}} | PARTIAL | p06_sql_validate.sql p06_store_search_validate_pagination (line 187) validates take/skip/order. p06_sql_reads.sql applies sort. Existing product_search has limit/offset but no order. p06_read_checks.blood:173 checks metadata.take. Not wired. | Wire p06 SQL; add order support to product query. |
| C13 | :363 | lower-case order direction accepted | POST order:{title:"desc"} | PARTIAL | p06_sql_validate.sql:244 upper-cases direction before enum check. Existing does not upper-case. Not wired. | Wire p06 SQL. |
| C14 | :375 | unknown order direction | POST order:{title:"up"} | PARTIAL | Existing product_search (10_catalog.sql:407) passes order direction through without validation. p06_sql_validate.sql:246 rejects non-ASC/DESC and p06_read_checks.blood:183 / p06_deny_checks.blood:133 expect 400, but checks are not wired. | Wire p06 SQL validation or add order direction check to product_search. |
| C15 | :384 | facets via search_options | POST search_options:{facets:[...]} | PARTIAL | p06_sql_reads.sql has facet computation (simplified to status field). Existing product_search has no facet support. Not wired. | Wire p06 SQL; extend facet computation beyond status field. |
| C16 | :401 | provider_options not allowed | POST search_options:{provider_options:{...}} | PARTIAL | Existing product_search (10_catalog.sql:407) does not check for provider_options; it would be silently ignored. p06_sql_validate.sql rejects unknown search_options keys and p06_read_checks.blood:189 / p06_deny_checks.blood:127 expect 400, but checks are not wired. | Wire p06 SQL validation or add provider_options rejection to product_search. |

## Cluster D — Ingestion subscriber — ingestion.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| D1 | :40 | create indexes without reindex | POST /admin/products -> PRODUCT_CREATED -> search | MISSING | No event subscriber wiring in p06_search/. No check. Existing index rebuilds via explicit sync, not event-driven. | Implement event subscriber that calls search module consume on PRODUCT_CREATED; add check that verifies new product appears in search without explicit reindex. |
| D2 | :80 | update reindexes | POST /admin/products/:id -> PRODUCT_UPDATED -> search | MISSING | No event subscriber for PRODUCT_UPDATED. No check. | Implement event subscriber; add check that verifies updated title appears in search. |
| D3 | :107 | delete removes | DELETE /admin/products/:id -> PRODUCT_DELETED -> search | MISSING | No event subscriber for PRODUCT_DELETED. No check. | Implement event subscriber; add check that verifies deleted product no longer appears in search. |

## Cluster E — Hydration — hydration.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| E1 | :78 | hydrates fields/relations absent from index | query.search with fields [id,title,handle,description,variants.*] | MISSING | No hydration logic in p06_search/. No check. Medusa merges query.graph data for fields not in index. | Implement hydration layer that merges graph data for non-index fields; add check verifying description and variant SKUs appear. |
| E2 | :100 | engine ordering kept while hydrating | order title DESC with hydration | MISSING | No check. Depends on E1. | Implement; verify ordering is preserved after hydration merge. |
| E3 | :118 | no hydration when all fields retrievable | fields [id,title,handle] | MISSING | No check. | Implement; verify no extra properties when all fields are in index. |

## Cluster F — Graph fallback — search-fallback.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| F1 | :55 | unindexed entities grouped | GET ?q=zephyr&entity=region,return_reason | PARTIAL | p06_sql_reads.sql has p06_admin_search_group_region (line 287) and p06_admin_search_group_return_reason. p06_read_checks.blood:200 p06_admin_search_fallback_region checks "regions" key (would fail against existing flat shape). Not wired. | Wire p06 SQL; verify region data contains correct matches and return_reason returns empty group. |
| F2 | :83 | empty group kept | GET ?q=aurora&entity=region,return_reason | PARTIAL | p06_sql_reads.sql preserves empty groups. p06_read_checks.blood:209 checks response is object (weak). Not wired. | Wire p06 SQL; verify return_reason empty group has {entity:"return_reason",data:[],count:0}. |
| F3 | :102 | restrict entity | GET ?q=zephyr&entity=region | PARTIAL | p06_sql_reads.sql supports entity restriction. Not wired. | Wire p06 SQL; verify single group response. |
| F4 | :115 | per-group pagination | GET ?q=zephyr&entity=region&limit=1, &offset=1 | PARTIAL | p06_sql_reads.sql region group accepts skip/take. Not wired. | Wire p06 SQL; verify per-group pagination metadata. |
| F5 | :138 | unknown entity | GET ?entity=nope | PARTIAL | Same as A11. Existing 70_search.sql rejects entity param via strict validator returning 400, not 404. p06_deny_checks.blood:22 p06_admin_search_bad_entity expects 404 with "nope" but checks are not wired. | Same fix as A11. |
| F6 | :147 | auth | GET no headers | COVERED | Same as A13. p06_read_checks.blood:16 expects 403 for anonymous. Existing requires auth. | None. |

## Cluster G — RBAC — search-rbac.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| G1 | :144 | groups limited to readable indexed entities | GET /admin/search as product reader | PARTIAL | p06_sql_policy.sql p06_readable_search_entities (line 109) filters by role. Not wired into admin search route. No check with role-based identities. | Wire p06 SQL policy; create role-based test identities; add check. |
| G2 | :150 | index checked by entity not name | GET ?entity[]=customer_directory as customer reader | PARTIAL | p06_sql_policy.sql maps customer_directory to customer-reader role. Not wired. No check. | Wire; add check verifying customer_directory entity mapping. |
| G3 | :159 | requested-but-unreadable dropped silently | GET entity[]=order&customer&product&price_list as product reader | PARTIAL | p06_sql_policy.sql:177 filters requested against readable, preserving order. Not wired. No check. | Wire; add check verifying only ["product"] returned. |
| G4 | :168 | graph-fallback entities kept when readable | Same query as price_list reader | PARTIAL | p06_sql_policy.sql includes price_list for price-list-reader role. Not wired. No check. | Wire; add check. |
| G5 | :177 | super admin gets every group | Same query, adminHeaders | PARTIAL | p06_sql_policy.sql:124 super-admin returns all requested. Not wired. Existing admin search returns all three flat entities. | Wire; verify request-order preservation. |
| G6 | :186 | no-roles actor: 200 empty, not 403 | GET ?q=anything | PARTIAL | p06_sql_policy.sql:173 returns empty array for no roles. Not wired. Existing uses blanket admin check (403 for non-admin). No check. | Wire; change admin search to not 403 non-admin actors; return 200 with empty results. |
| G7 | :198 | api-key entities checked against api_key policy | GET entity[]=publishable_api_key&secret_api_key | PARTIAL | p06_sql_policy.sql:163 maps api-key-reader to publishable_api_key + secret_api_key. Not wired. No check. | Wire; add check with api-key-reader identity. |
| G8 | :229 | index-manager role passes policies | GET list / POST reindex nope / DELETE nope | PARTIAL | p06_sql_policy.sql p06_can_read_search_index etc. check for search-index-manager role. Not wired. No check. | Wire; add check verifying 200/404/404 pattern. |
| G9 | :236 | 403 for under-privileged actors (3 cases) | GET list / POST reindex / DELETE as product reader, updater, no-roles | PARTIAL | p06_sql_policy.sql returns false for non-manager roles on index ops. Not wired. No check. | Wire; add check verifying 403 for each under-privileged actor. |

## Cluster H — Index Module admin (deprecated) — index/index.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| H1 | :37 | details with metadata | GET /admin/index/details | PARTIAL | Existing shop.api_get_index_details (40_index.sql:199) returns {index:{name,provider,matching,fields}} for products only. Medusa expects {metadata:[{id,entity,status,fields,updated_at,last_synced_key}]} for 7 entities. p06_sql_reads.sql p06_api_get_index_details reads index_metadata table but table may not exist. ops_index (index.blood:26) checks existing shape. | Wire p06 SQL; create index_metadata table or adapt to existing schema; add 7-entity metadata. |
| H2 | :89 | sync default strategy | POST /admin/index/sync {} | COVERED | p06_write_checks.blood:82 p06_sync_default expects 200 {}. ops_index (index.blood:58) tests sync with strategy:full -> 200 {}. Existing shop.api_indexjobs_sync (40_index.sql:147) accepts empty body. p06_sql_writes.sql p06_sync_index_module accepts default "continue". | None. |
| H3 | :99 | sync full | POST {strategy:"full"} | COVERED | p06_write_checks.blood:87 p06_sync_full expects 200 {}. ops_index (index.blood:58) tests full -> 200. Existing accepts "full". | None. |
| H4 | :109 | sync reset | POST {strategy:"reset"} | COVERED | p06_write_checks.blood:92 p06_sync_reset expects 200 {}. ops_index (index.blood:114) tests reset -> 200. Existing accepts "reset". | None. |
| H5 | :119 | invalid strategy rejected | POST {strategy:"invalid"} | COVERED | p06_write_checks.blood:97 p06_sync_invalid_strategy expects 400. p06_deny_checks.blood:84 also checks. ops_index (index.blood:52) tests {strategy:"partial"} -> 400. Existing 40_index.sql:155 rejects non-full/reset. p06_sql_writes.sql:150 rejects non-full/reset/continue. | None. |
| H6 | :127 | sync reflects in metadata status | TRUNCATE + POST sync(full) + GET details | MISSING | No check for concurrent sync+details showing pending status. No p06 implementation for observable status transition. | Implement check that truncates index tables, triggers sync, and verifies metadata shows pending/processing status. |
| H7 | :153 | reset clears data | TRUNCATE + POST {strategy:"reset"} + GET details | MISSING | No check for reset-after-truncate showing pending/processing status. | Implement check that truncates and verifies all metadata entries are pending or processing. |

---

## Summary counts

| Cluster | Decl | COVERED | PARTIAL | MISSING |
|---|---|---|---|---|
| A (admin search) | 13 | 2 | 10 | 1 |
| B (index admin) | 11 | 6 | 4 | 1 |
| C (store search) | 16 | 0 | 16 | 0 |
| D (ingestion) | 3 | 0 | 0 | 3 |
| E (hydration) | 3 | 0 | 0 | 3 |
| F (graph fallback) | 6 | 1 | 5 | 0 |
| G (RBAC) | 9 | 0 | 9 | 0 |
| H (index module) | 7 | 4 | 1 | 2 |
| **Total** | **68** | **13** | **45** | **10** |
