# P06 Declaration Ledger — Search engine, ingestion, hydration, fallback, index admin

Ground truth: Medusa 2.25.6 integration specs and route handlers.
68 declarations across 7 spec files. Native status assessed against the running route dispatch
(existing `shop.api_*` SQL functions wired through `operations.blood`), NOT the p06_ SQL
functions which are authored but not yet connected (see PATCHES.md).

Legend: COVERED = route behavior matches Medusa contract and a check exercises it.
PARTIAL = SQL logic exists in p06_search/ but is not wired into the route dispatch, or the
existing route covers part of the contract. MISSING = no implementation and no check.

Audit note (2026-12-31): this ledger was previously scored against evidence that does not exist.
Corrected here. The three files `p06_read_checks.blood`, `p06_write_checks.blood` and
`p06_deny_checks.blood` are **not present anywhere in the repository** (`find native -name
'*_checks.blood'` returns nothing), so every `p06_*_checks.blood:N` citation is void. Each one is kept
only inside a row that names it as void, and supports no status by itself. The `p06_sql_reads.sql` / `p06_sql_writes.sql` / `p06_sql_validate.sql` /
`p06_sql_policy.sql` files exist only under `guides/parity/p06_search/prototype/`; no loader,
`run.sh`, `native/install.sh` glob or suite references them, so they are unintegrated source
declarations and are **not** parity evidence.

## What is actually live for this lane

Handlers (`native/admin/*/*.sql`, loaded by the `install_commerce_schema` glob at
`native/install.sh:5`, which skips `native/admin/p[0-9][0-9]_*` except p13/p19):

| Route | Dispatch arm | Handler |
| --- | --- | --- |
| GET /admin/search | `native/sql/91_admin.sql:502` (route 521) | `shop.api_get_search` — `native/admin/ops/70_search.sql:1` |
| GET /admin/search-indexes | `native/sql/91_admin.sql:540`→`:503` (route 540) | `shop.api_get_search_indexes` — `native/admin/ops/40_index.sql:191` |
| GET /admin/index/details | `native/sql/91_admin.sql:504` (route 541) | `shop.api_get_index_details` — `native/admin/ops/40_index.sql:199` |
| POST /admin/search-indexes/{id}/reindex | `native/sql/91_admin.sql:485` (route 1060) | `shop.api_indexjobs_reindex` — `native/admin/ops/40_index.sql:98` |
| DELETE /admin/search-indexes/{id} | `native/sql/91_admin.sql:486` (route 1061) | `shop.api_indexjobs_delete` — `native/admin/ops/40_index.sql:161` |
| POST /admin/index/sync | `native/sql/91_admin.sql:487` (route 1062) | `shop.api_indexjobs_sync` — `native/admin/ops/40_index.sql:147` |
| POST /store/search | `native/sql/90_request.sql:51` (action `product_list`) | `shop.product_list` — `native/sql/10_catalog.sql:57` |

Route constants resolve in `admin/admin/adminroutes.blood:154,173,174,367-369`; the URL table is
`admin/operations.blood:916,954,956,358,360,362` and `:1172` for `/store/search`.
`admin/operations.blood` survives staging; `admin/storage.blood` does **not** — but only in the mode
that matters here. `run.sh:128` opens `if [ "$prototype" = true ]` and `run.sh:130` copies
`native/storage.blood` over it inside that branch; `run.sh:381` prints the same flag as
`native=$prototype`, so prototype-flagged **is** the native regime. In it the store-search binding is
`native/storage.blood:9` (`DISCOVERY_FIND => "product_list"`), not `admin/storage.blood:210`
(`.DiscoveryFind => admin.discovery.find`). In the unflagged legacy regime the `admin/` copy stays in
place and those conclusions reverse — every row below is graded against the native regime only.

Executed Blood checks for this lane: `ops_search` (`native/admin/ops/search.blood:3`) and
`ops_index` (`native/admin/ops/index.blood:18`) are reached through
`native/admin/ops/study.blood:9-10` → `native/http/native_study.blood:43` → `after_study()` →
`native/http/after_main.blood:6`, and `run.sh:395` does run `storefront.aftersales.main`. These are
serial lifecycle trials, not registered Medusa parity suites. They DO support COVERED for the
behaviour they assert; the missing registered suite is recorded per row as a separate axis in
"Still required" with the wording *no executed proof (suite not listed in upstream/confirmed.txt)*.
That marker sits on the **11 COVERED rows only** (`A12 A13 B2 B4 B5 B8 F6 H2 H3 H4 H5`), not on all 68; the
PARTIAL and MISSING rows carry the same gap in their "Still required" cell (53 rows name a registered suite).
No p06 **route** appears in any of the 103 manifests: `grep -rnE "admin/search|store/search|search-index|/admin/index"
examples/commerce/upstream/parity --include='*.mjs' --include='*.mts'` returns nothing. That is not the same as
there being no search-adjacent suite. Besides the registered `product-sku-search` — whose `cases.mjs` calls
`"/admin/products?q=UNIQUE-SKU-12345"` and `"/admin/products?q=TEST-SKU"`, so it never reaches `/admin/search` —
`upstream/parity/` holds two authored but **unregistered** suites named for this lane, `search-admin-ordering`
and `search-store-categories`, and both range the lane's `universe.tsv` spec files. Rev 3 recorded
`product-sku-search` as the only search-adjacent entry; that was wrong.

Inert lane code: `lane_search_store_study()` (`native/admin/lane-search-store/search_store.blood:14`)
has **zero call sites** — `grep -rn lane_search_store_study --include='*.blood'` returns only its own
definition. `run.sh:144-149` stages the file into the trials package (inside the same native branch, gated
at `run.sh:139`), but nothing invokes it. The
file's own comment states this. Nothing in this lane may cite it as executed behaviour.

Executed-proof axis, measured **two ways** — per row against the 103 `upstream/parity/*/ranges.json`
manifests by `(spec file, spec line)`, and per lane declaration against `upstream/universe.tsv`. Rev 3 ran
only the first and read it as the second, which is why it reported a lane with no suite anywhere.

The two populations are **disjoint**. `upstream/universe.tsv` assigns exactly three spec files to
`p06_search` (`product-category/admin/product-category.spec.ts` 35, `product-category/store/product-category.spec.ts`
11, `product/admin/product-sku-search.spec.ts` 6 = 52 declarations), while all 68 rows below are keyed to the
seven `search/`- and `index/`-scoped files (`search.spec.ts` 24, `store-search.spec.ts` 16,
`search-fallback.spec.ts` 6, `search-rbac.spec.ts` 9, `ingestion.spec.ts` 3, `hydration.spec.ts` 3,
`index/index.spec.ts` 7). Those seven never enter the lane score at all: `check.mjs` builds its spec list with
`files.filter(path => path.split("/")[4] === scope …)` for `scope` in `store`/`admin`, and for
`integration-tests/http/__tests__/search/search.spec.ts` segment 4 is the filename, not a scope — so they are
outside `universe.tsv` by construction, not by omission. Every one of the 68 cited lines was re-resolved as a
real `it`/`test` declaration, and the per-file declaration totals equal the cited counts exactly (24/24, 16/16,
6/6, 9/9, 3/3, 3/3, 7/7), so the rows are complete for their own files.

| Category | Ledger rows (68) | Lane declarations (52) | How it was measured |
| --- | --- | --- | --- |
| no suite authored | **68** | 0 | No manifest ranges any of the seven files: from `examples/commerce`, `grep -lF -e "search.spec.ts" -e "store-search" -e "ingestion" -e "hydration" -e "search-fallback" -e "search-rbac" -e "index/index" upstream/parity/*/ranges.json` matches only `upstream/parity/product-sku-search/ranges.json`, and only via its own `product-sku-search.spec.ts` substring (972 range entries across 103 manifests scanned). |
| outside the lane universe | **68** | 0 | The seven files are absent from `universe.tsv`; `awk -F'\t' '$1=="p06_search"' upstream/universe.tsv` prints only the three product-category / sku-search rows. |
| authored, not registered | 0 | **2** | `search-admin-ordering` (absent from `confirmed.txt`) ranges `product-category/admin/product-category.spec.ts#766` and `#779` — precisely the two lines the auditor prints as `gap …product-category.spec.ts#766` / `#779`. |
| registered | 0 | **50** | From `examples/commerce`: `node upstream/check.mjs /tmp/medusa-ref --gaps`, exit 0 → `p06_search 50 of 52 confirmed declarations` (96.2%, the best of the 20 lanes; next are `p10_translation 45 of 61` and `p20_catalog 48 of 70`). 33 come from the registered `product-category` suite, 6 from `product-sku-search`, 11 store-side from `sources.json` (`7` under `cases`, `4` under `visibility/visibility-category.mjs`). |
| blocked-duplicate | 0 | **11** | All 11 of `search-store-categories`' range starts (`130 145 168 179 254 267 280 292 332 356 391`) already sit in the shared `used` set via `sources.json`, so the suite can **never** join `confirmed.txt` as it stands: `check.mjs` hands confirmed suites the shared set (`const seen = confirmed.has(suite) ? used : new Set()`) and `verify()` asserts `!seen.has(key)`. Observed by adding the name to a scratch copy of `confirmed.txt` outside the repo: `AssertionError … Duplicate case …product-category/store/product-category.spec.ts#130`, exit 1. |
| registered but line outside ranges | 0 | 0 | — |

The lane gap is therefore **one line of `confirmed.txt`**, not seven suites: registering
`search-admin-ordering` was observed to take the lane from 50 to full — `p06_search 52 of 52 confirmed
declarations`, exit 0 — because its two keys are disjoint from `product-category`'s 33. Registering
`search-store-categories` first requires dropping the 11 overlapping `sources.json` pins, so its 11 lane
declarations are blocked-duplicate **and** simultaneously already registered through `sources.json`; it is not
a coverage gain, only a runner change. None of this reaches the 68 rows: 0 rows are blocked by it, because no
row cites a `product-category` spec. The blocker belongs to the lane score, and any future re-key of this
ledger onto `universe.tsv` would inherit it.

| p06 lane spec (universe.tsv) | decl | registered via | authored, unregistered |
| --- | --- | --- | --- |
| `product-category/admin/product-category.spec.ts` | 35 | `product-category` ×33 | `search-admin-ordering` ×2 (`#766`, `#779`) |
| `product-category/store/product-category.spec.ts` | 11 | `sources.json` ×11 | `search-store-categories` ×11, all 11 colliding |
| `product/admin/product-sku-search.spec.ts` | 6 | `product-sku-search` ×6 | — |

Both unregistered suites exercise `/admin/product-categories` and the store category reads
(`search-admin-ordering/run.test.mjs`: `const path="/admin/product-categories"`), not one of the six p06
search routes, so neither can supply executed proof for any row here. The marker *no executed proof (suite not
listed in upstream/confirmed.txt)* therefore still means "the suite has not been written" on every row that
carries it — but that is a statement about `search/*.spec.ts`, not about the lane, and the lane is the
**most-covered in the tree** at 50 of 52 (`p03_cart 18 of 151`, `p05_product 8 of 189`, `p08_payment 27 of 66`
are the next closest in the same run).

Store search has **two implementations, and this ledger grades the one that is routed**. `admin/catalog/discovery.blood`
is a complete Medusa-shaped storefront search: `pub fn find` at `:29`, batch `queries` unrolled at `:41`
with `pagination.take`/`pagination.skip` at `:51-52`, and the grouped `{results:[{hits,nbHits}]}` envelope
emitted at `:89`. Its body validator `read()` (`:104-136`) is strict: the key allowlist at `:107-110`
returns `.None` for anything outside `q/queries/entity/filters/limit/offset/fields/pagination`, batch size
is bounded 1-20 at `:123`, and `entity` is pinned to `product` at `:130`. It is wired at
`admin/storage.blood:210` (`.DiscoveryFind => admin.discovery.find`) — the file `run.sh:130` replaces in the
native regime, where `native/storage.blood:9` binds `DISCOVERY_FIND` to the SQL action `product_list`
instead. So `discovery.blood` compiles and is present in the native build but has no route into it, and
every C-cluster grade below is against `product_list`. `order` is unsupported in both paths, and there is no
fallback registry in either. One correction to an earlier draft of this note: `read_scope()`
(`storefront/checks/read_scope.blood:3`) is reached from `storefront/verify.blood:347` → `check()` (`:174`)
→ `pub fn main` (`:495`), which `run.sh:438` builds and `run.sh:439` runs (`MARKET_VERIFY_PHASE=base`) under
the `verify)` case at `run.sh:435`. That case only takes the **non-native** route: `sh run.sh verify` leaves
`prototype=false`, so `run.sh:130` never fires and `admin/storage.blood` stays mounted, and
`sh run.sh prototype verify` is rewritten to `trial` at `run.sh:33` without ever reaching `verify)`. Those
assertions therefore exercise the legacy `discovery.find`, not the native route — they prove the contract is
implemented somewhere, never that the dispatched handler satisfies it.

RBAC enforcement **is live and generic**, and was initially mis-recorded here as unwired. It is not a side
check: `native/admin/lane-rbac-admin/10_authorization_gate.sql:95-105` issues
`CREATE OR REPLACE FUNCTION shop.admin_request(...)` from the preserved `prosrc` (`:85`) and splices the
guard `IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'; END IF;` at `:101` ahead of the whole
dispatch body, so it covers every arm in `native/sql/91_admin.sql:32-547` including all six p06 arms. The
directory is `lane-rbac-admin/`, not `p[0-9][0-9]_*`, so `native/install.sh:7-8` loads it, and no later
file redefines `shop.admin_request` to clobber the wrap. What is **not** true is that any p06 route is
enrolled: `shop.p01_refused` (`10_authorization_gate.sql`, `CREATE OR REPLACE FUNCTION shop.p01_refused(t text, who text, route integer, payload text)`)
returns false immediately when the route has no policy row — `SELECT EXISTS (SELECT 1 FROM public.rbac_route_policy guarded
WHERE guarded.route = p01_refused.route) INTO denied;` then `IF NOT denied THEN` — and the only
`INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES` in the package is
`native/admin/lane-rbac-admin/00_policy_map.sql`, whose VALUES rows govern exactly routes
**170, 512, 544, 862, 863, 1125, 1126, 1127** (`grep -rn "INSERT INTO public.rbac_route_policy" --include='*.sql' --include='*.blood' examples/commerce`
→ one hit, that statement; route ids read off the same block). Routes 521, 540, 541, 1060, 1061 and 1062 are absent, so the
gate passes them through. The Blood tier that remains is binary and tests membership, not permission:
`storefront/auth.blood` maps each token to `admin.identity.Actor { tenant, subject, admin }` —
`"Bearer alice" => .Some(admin.identity.Actor { tenant: "demo", subject: "alice", admin: false })` — and the
actor struct carries no permission list. What rev 3 concluded from that, that an under-privileged **admin** is
therefore unconstructible, is now false, and the deny rows are re-grounded on it below.
The per-capability resolver that would add a third tier, `.Indexread => admin.indexread.run` →
`admin/jobs/indexread.blood`, is discarded by the native staging copy in `run.sh`, `native/storage.blood`
declares no `.Extended` resolvers at all, and the resolver itself is likewise binary
(`if !actor.admin { fail admin.db.Error.Denied }`). Blood-layer deny rows are graded on `.Admin` membership;
policy-layer deny rows are graded on `rbac_route_policy` enrollment, which is where the G cluster now fails.

Citation integrity: every `file:line` retained below was re-resolved to the **enclosing function span**,
not just checked for file existence. Spans in the loaded files are `shop.api_get_search`
`70_search.sql:1-54`; `shop.ops_index_build` `40_index.sql:3-96`, `api_indexjobs_reindex` `:98-145`,
`api_indexjobs_sync` `:147-159`, `api_indexjobs_delete` `:161-189`, `api_get_search_indexes` `:191-197`,
`api_get_index_details` `:199-213`; `shop.requested_channel` `10_catalog.sql:1-13`, `product_rows`
`:15-36`, `product_get` `:38-55`, `product_list` `:57-102`; `shop.request_result` `90_request.sql:3-146`;
`shop.admin_request` `91_admin.sql:32-547`. All cited admin lines fall inside the function they are
attributed to; the two remaining out-of-span references are `10_catalog.sql:407` on C1 and C14, kept
deliberately as **negations** — the file is 102 lines, so the line proves `shop.product_search` does not
exist.

Status rule applied per row, in this file's existing vocabulary: **COVERED** requires a live native
handler (loaded path + reachable entry) and a row-level citation opened and read during this audit.
**PARTIAL** = the route dispatches live but a named behaviour gap remains. **MISSING** = nothing
reachable implements the declaration. Registered-suite proof is tracked separately inside
"Still required", not as a status gate. Where a prior row cited a phantom `p06_*_checks.blood` line
but a genuine loaded handler exists, that handler citation has been restored rather than dropped.

---

## Cluster A — Admin search (GET /admin/search) — search.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| A1 | search.spec.ts:123 | searches every indexed entity and groups results | GET /admin/search?q=zephyr | PARTIAL | Live `shop.api_get_search` (`native/admin/ops/70_search.sql:1`, arm `native/sql/91_admin.sql:502`) returns flat `{q,window,products,orders,customers}`, not Medusa `{results:[{entity,data,count,offset,limit}]}`. No registered suite. | Add a `run.test.mjs` under a new `upstream/parity/search-admin-groups/`, register it in `upstream/confirmed.txt`, and reshape to grouped entity output incl. indexed+fallback entities. |
| A2 | :149 | empty group kept, not dropped | GET ?q=shoe | PARTIAL | Live handler keeps empty result arrays via `coalesce(...,'[]')` at `70_search.sql:49-51`, but on flat keys, not Medusa groups. No registered suite. | Registered suite asserting an empty `{entity,data:[],count:0}` group survives serialization. |
| A3 | :161 | prefix match on last term | GET ?q=zep, ?q=zephyr sh | MISSING | Live handler is substring-only ILIKE (`70_search.sql:16,22`); no Meilisearch `match_strategy:"last"` prefix semantics anywhere reachable. | Implement last-term prefix matching in the live handler; add registered suite. |
| A4 | :178 | restrict to requested entity | GET ?q=zephyr&entity=product | MISSING | Live handler rejects any param other than `q` at `70_search.sql:8` (`body - 'q' <> '{}'` → 400). `entity` cannot reach the handler. | Accept `entity` in the route, filter to the requested group, register a suite. |
| A5 | :191 | comma-separated entities keep request order | GET ?entity=customer,product | MISSING | Same 400 rejection at `70_search.sql:8`; no entity iteration exists in the live handler. | Implement ordered multi-entity dispatch; registered suite. |
| A6 | :204 | no q returns every doc of entity | GET ?entity=product | MISSING | Live handler requires `q` to be a 1–64 byte string (`70_search.sql:9-10`) → 400. No NULL-term path. | Implement omitted-`q` full-scan path; registered suite. |
| A7 | :215 | per-entity pagination | GET ?entity=product,customer&limit=1 then &offset=1 | MISSING | Live handler hardcodes `LIMIT 20` (`70_search.sql:28,37,45`) and rejects `limit`/`offset` (`:8`). | Per-group skip/take; registered suite. |
| A8 | :247 | documents expose exactly index fields | GET ?entity=product&q=zephyr | PARTIAL | Live handler projects `{id,title,unit_price,stock}` (`70_search.sql:20`); Medusa index fields are `{handle,id,sales_channel_ids,status,title}`. Reachable but wrong field set. | Align projection with the index definition; registered suite on field keys. |
| A9 | :258 | unindexed-but-registered entity queries DB | GET ?entity=region | MISSING | `70_search.sql` has no region path, and `entity` never reaches the handler (`:8`). | Add graph-fallback registry incl. region; registered suite. |
| A10 | :270 | mixed engine + DB in one call | GET ?q=zephyr&entity=product,region | MISSING | No per-entity engine/fallback dispatch in the live handler; `entity` rejected at `:8`. | Implement mixed-source dispatch; registered suite. |
| A11 | :296 | entity neither indexed nor in fallback registry | GET ?entity=nope | MISSING | Live handler returns 400 for any non-`q` param (`70_search.sql:8`); Medusa wants 404 naming the entity. No 404 path reachable. | Return 404 with the entity name in the message; registered deny suite. |
| A12 | :305 | unknown query param rejected (strict validator) | GET ?q=zephyr&fields=id | COVERED | Live `shop.api_get_search` (`native/admin/ops/70_search.sql:1`, arm `native/sql/91_admin.sql:502`) rejects any query param other than `q` at `70_search.sql:8` (`body - 'q' <> '{}'::jsonb` → 400); `native/admin/ops/search.blood:7` asserts `?query=tea`, `?q=tea&q=mug`, `?q=tea&limit=1` → 400 and `run.sh:395` executes that chain. The earlier `p06_deny_checks.blood:17` citation is void (file absent); the handler citation stands. | no executed proof (suite not listed in upstream/confirmed.txt) |
| A13 | :313 | requires auth | GET no headers | COVERED | Route admits `.Admin` at `admin/operations.blood:917`, gating `shop.api_get_search` (`native/admin/ops/70_search.sql:1`, arm `native/sql/91_admin.sql:502`); `native/admin/ops/search.blood:5-6` asserts alice → 403 and unknown → 403. `p06_read_checks.blood:16` is void. Divergence kept: Medusa answers 401, Bloodline 403. | no executed proof (suite not listed in upstream/confirmed.txt); decide and document 401 vs 403. |

## Cluster B — Index admin — search.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| B1 | :321 | lists indexes with fields + status | GET /admin/search-indexes | PARTIAL | Live `shop.api_get_search_indexes` (`40_index.sql:191`, arm `:503`) returns a hardcoded single index `{name:'products',provider,documents,indexed}` + `count:1`. Missing `enabled`, `entity`, `status`, `last_synced_at`, `fields`. No registered suite. | Wire real `search_index` rows, add the missing metadata fields and customer/customer_directory indexes; registered suite. |
| B2 | :364 | requires auth | GET unauth | COVERED | `.Admin` admission at `admin/operations.blood:955` gates `shop.api_get_search_indexes` (`native/admin/ops/40_index.sql:191`, arm `native/sql/91_admin.sql:503`); `native/admin/ops/index.blood:24` asserts alice → 403. `p06_read_checks.blood:84` is void. | no executed proof (suite not listed in upstream/confirmed.txt) |
| B3 | :372 | reindex single index from seed | POST /admin/search-indexes/product/reindex {} | PARTIAL | Live `shop.api_indexjobs_reindex` (`40_index.sql:98`, arm `:485`) returns 200 `{job_id,indexes:[rid]}` (`:143`); Medusa expects 202, and `rid <> 'products'` is a hard 404 (`:141`) so `product` fails. Staged `index.blood:80` asserts 200+job_id. No registered suite. | Change to 202, accept the `product` alias, and cover with a registered suite. |
| B4 | :399 | since must be a date | POST body {since:"yesterday"} | COVERED | Live `shop.api_indexjobs_reindex` (`native/admin/ops/40_index.sql:98`, arm `native/sql/91_admin.sql:485`) type-checks and regex-validates `since` at `40_index.sql:117-127` → 400, including a cast guard at `:122-126`; `native/admin/ops/index.blood:45-49` asserts `{"since":"yesterday"}` and `{"since":1700000000}` → 400. Prior cite `:39` was wrong (a `jsonb_build_object` inside `ops_index_build`) and `p06_write_checks.blood:23` is void. | no executed proof (suite not listed in upstream/confirmed.txt) |
| B5 | :411 | unknown body field rejected | POST body {nope:true} | COVERED | Strict validator at `native/admin/ops/40_index.sql:110` (`body - ARRAY['since','filters','strategy'] <> '{}'` → 400) inside the live `shop.api_indexjobs_reindex`; `native/admin/ops/index.blood:45` asserts `{"zone":1}` → 400. Prior cite `:31` was wrong (a `SELECT s.plan->'documents'`) and `p06_write_checks.blood:27` is void. Divergence kept: `/admin/index/sync` applies no equivalent check (`40_index.sql:151-153`) — see H2. | no executed proof (suite not listed in upstream/confirmed.txt) |
| B6 | :423 | reindex unregistered index | POST /admin/search-indexes/nope/reindex {} | PARTIAL | Live 404 at `40_index.sql:141`; staged `index.blood:40` asserts `/orders/reindex` → 404. No registered suite. | Registered suite; assert the 404 message names the index rather than only rejecting non-`products`. |
| B7 | :436 | delete unregistered index | DELETE /admin/search-indexes/nope | PARTIAL | Live 404 at `40_index.sql:170`; staged `index.blood:41` asserts cold drop → 404. No registered suite. | Registered suite; 404 message must contain the index name. |
| B8 | :445 | delete requires auth | DELETE unauth | COVERED | Live `shop.api_indexjobs_delete` (`native/admin/ops/40_index.sql:161`, arm `native/sql/91_admin.sql:486`) rejects an empty tenant with 403 at `40_index.sql:168`, beneath the `.Admin` admission at `admin/operations.blood:360`; `native/admin/ops/index.blood:36-37` asserts alice and unknown → 403. `p06_write_checks.blood:53` is void, and it claimed 401 — the handler never returns 401. | no executed proof (suite not listed in upstream/confirmed.txt); reconcile 401 vs 403 with Medusa. |
| B9 | :453 | delete drops every version + rows | DELETE /admin/search-indexes/customer | PARTIAL | Live handler deletes from `search_index_sync`, `search_index_version`, `search_postgres_index`, `search_index` (`40_index.sql:182-186`) and returns `deleted_versions` (`:187`) — but only for `rid = 'products'`; `customer` is rejected 404 at `:170`. Staged `index.blood:10-15` checks shape. No registered suite, no DB invariant check. | Support the `customer` index, add a post-delete count-zero invariant, status reset to `pending`, and a registered suite. |
| B10 | :495 | delete is idempotent no-op | DELETE customer twice | MISSING | **Demoted from PARTIAL.** Live behavior contradicts the contract: the second delete hits `40_index.sql:174-175` (`NOT FOUND` → 404), and staged `index.blood:72` asserts exactly that 404. Medusa wants 200 with `deleted_versions:0`; nothing reachable produces it. | Return 200 with `deleted_versions:0` for an already-absent index; registered suite. |
| B11 | :512 | rebuild after migration | createIndexMigrationPlan → execute → reindex → search | MISSING | No migration-plan orchestration in any loaded SQL (`native/admin/ops/40_index.sql` defines only build/reindex/sync/delete/list/details). No check. | Implement the plan/execute/reindex/search cycle; registered suite. |

## Cluster C — Store search (POST /store/search) — store-search.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| C1 | :145 | batch: one result per query, in order | POST {queries:[...]} | MISSING | Prior evidence was fabricated: there is **no** `shop.product_search` function and `native/sql/10_catalog.sql` is 102 lines, so `10_catalog.sql:407` cannot exist. The live handler is `shop.product_list` (`10_catalog.sql:57`), which reads only `q`/`limit`/`offset` and returns `{count,products,[limit,offset,q]}` — no `queries` array, no `{results:[{hits,metadata}]}` shape. Batch search **is** implemented in the unrouted `admin/catalog/discovery.blood` (`find:29`, `queries:41`, `{results:[{hits,nbHits}]}:89`) — a wiring gap, not a missing feature. | Implement batch queries and the Medusa response shape; registered suite. |
| C2 | :173 | single query outside batch | POST {entity, filters} | PARTIAL | `q` is supported live (`10_catalog.sql:61,85`), but the response shape differs and `entity`/`filters` are ignored. The unrouted `discovery.blood:127-131` does read `entity`/`filters` but pins `entity` to `product` (`:130`), so multi-entity is not covered even there. No registered suite. | Add entity/filter handling and Medusa shape; registered suite. |
| C3 | :186 | registered index not opted into store | POST {queries:[{entity:"customer"}]} | MISSING | No 404 path for an unopted entity is reachable; `storefront/checks/read_scope.blood:13` (executed only in the legacy build, `run.sh:439`) shows that route answers 400, not 404, and `discovery.blood:130` pins `entity` to `product`. The exact "No search index named" message exists only in the unloaded `prototype/p06_sql_validate.sql`. | Implement and register the 404 with the exact Medusa message. |
| C4 | :205 | unregistered index | POST {queries:[{entity:"nope"}]} | MISSING | Same as C3 — no reachable 404 for unknown entities. | Implement; registered suite. |
| C5 | :216 | endpoint forces published status | POST filters {q:"zephyr"} | PARTIAL | Real and live: `10_catalog.sql:60` defaults `storefront` to true and `shop.product_rows` filters `p.status = 'published'` at `10_catalog.sql:33`; `90_request.sql:38` only clears it for privileged admin callers. No registered suite. | Registered suite asserting drafts are excluded on the store route. |
| C6 | :228 | scoped to key's sales channels | POST filters {handle:"zephyr-elsewhere"} | PARTIAL | Real and live: `shop.requested_channel` (`10_catalog.sql:62`) plus `shop.channel_allows` (`:86`, and inside `product_rows:33`). No registered suite, and it keys off the request, not a verified publishable-key→channel resolution. | Registered suite; resolve channels from the publishable key itself. |
| C7 | :240 | caller cannot widen | POST filters {status:"draft"}, {sales_channel_ids:...} | MISSING | No hard-filter merge exists; `filters` is never read by `product_list`, so caller-supplied status/channel values cannot be enforced as an AND. | Implement non-widenable filter merge; registered suite. |
| C8 | :256 | document keys == retrievable fields | POST filters handle | PARTIAL | Live handler returns `{id,title,unit_price,stock}` (`10_catalog.sql:83`), which is not the Medusa index field set, and `handle` is not among them. No registered suite. | Align the retrievable set; registered suite on document keys. |
| C9 | :275 | fields narrows hits | POST fields:["id","title"] | PARTIAL | Real: `90_request.sql:26-33` re-orders and projects fields when `filters->>'fields' ~ '^[a-z0-9_,]+$'`. Array form used by Medusa is not accepted by that regex. No registered suite. | Accept the array `fields` form; registered suite. |
| C10 | :293 | rejects non-retrievable fields | POST fields:["id","description","variants.*"] | MISSING | `90_request.sql:26` is a permissive `[a-z0-9_,]+` regex; `description` matches it and `variants.*` only fails the regex, producing no retrieval-list validation and none of the exact Medusa message. The allowlist at `discovery.blood:107-110` rejects unknown keys wholesale rather than validating `fields` against a retrievable list, so it does not close this either. | Implement a retrievable-field allowlist with the exact error; registered suite. |
| C11 | :318 | filters on index fields | POST filters {handle:"aurora-shoe"} | MISSING | `product_list` never reads a `filters` object; only substring `q` on title is live (`10_catalog.sql:85`). | Implement index-field filters; registered suite. |
| C12 | :329 | sort + paginate | POST pagination:{take:1,order:{title:"ASC"}} | PARTIAL | Pagination is live via `limit`/`offset` (`10_catalog.sql:63-80`) but the Medusa `pagination.take/skip` names are unsupported here and `order` is rejected outright. `discovery.blood:51-52` implements `pagination.take`/`skip` but neither path implements `order`, and `read:107-110` refuses an `order` key as unknown. Results always `ORDER BY id` (`10_catalog.sql:88`). No registered suite. | Implement take/skip and order; registered suite. |
| C13 | :363 | lower-case order direction accepted | POST order:{title:"desc"} | MISSING | No order-direction parsing exists in either implementation: `product_list` ignores `order`, and the unrouted `discovery.blood:107-110` rejects the key as unknown, so the contract cannot be met without new code. | Implement; registered suite. |
| C14 | :375 | unknown order direction | POST order:{title:"up"} | MISSING | No order support at all, so there is nothing to reject; the prior claim that `10_catalog.sql:407` "passes order direction through without validation" cites a nonexistent line. | Implement direction validation with 400; registered suite. |
| C15 | :384 | facets via search_options | POST search_options:{facets:[...]} | MISSING | No facet computation exists in the live handler; `search_options` is unread. | Implement facets; registered suite. |
| C16 | :401 | provider_options not allowed | POST search_options:{provider_options:{...}} | MISSING | `product_list` performs no strict body check (`90_request.sql:20-21` only blocks `admin`/`storefront`/`line_id`), so `search_options.provider_options` is silently ignored rather than rejected with 400. `discovery.blood:107-110` would reject it as an unknown key, but only on the legacy route. | Add strict `search_options` validation; registered suite. |

## Cluster D — Ingestion subscriber — ingestion.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| D1 | :40 | create indexes without reindex | POST /admin/products -> PRODUCT_CREATED -> search | MISSING | `grep -rn PRODUCT_CREATED native/` returns no subscriber; the index is only rebuilt by explicit `shop.ops_index_build` calls from reindex/sync (`40_index.sql:142,156`). | Implement the event subscriber; registered suite proving no explicit reindex. |
| D2 | :80 | update reindexes | POST /admin/products/:id -> PRODUCT_UPDATED -> search | MISSING | Same: no event wiring for PRODUCT_UPDATED in any loaded SQL or staged Blood. | Implement; registered suite. |
| D3 | :107 | delete removes | DELETE /admin/products/:id -> PRODUCT_DELETED -> search | MISSING | Same; `api_indexjobs_delete` removes index rows only on an explicit admin DELETE of the index (`40_index.sql:182-186`), not on product deletion. | Implement; registered suite. |

## Cluster E — Hydration — hydration.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| E1 | :78 | hydrates fields/relations absent from index | query.search with fields [id,title,handle,description,variants.*] | MISSING | No hydration layer in any live handler; the field projection at `90_request.sql:26-33` can only narrow the already-returned columns, never fetch relations. | Implement graph merge for non-index fields; registered suite. |
| E2 | :100 | engine ordering kept while hydration | order title DESC with hydration | MISSING | Depends on E1 and on order support, neither of which exists. | Implement; registered suite. |
| E3 | :118 | no hydration when all fields retrievable | fields [id,title,handle] | MISSING | No hydration code path exists to skip. | Implement; registered suite. |

## Cluster F — Graph fallback — search-fallback.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| F1 | :55 | unindexed entities grouped | GET ?q=zephyr&entity=region,return_reason | MISSING | `70_search.sql` has no region or return_reason path, and `entity` is rejected at `:8`. The group functions cited previously live only in the unloaded `prototype/p06_sql_reads.sql`. | Implement a fallback registry; registered suite. |
| F2 | :83 | empty group kept | GET ?q=aurora&entity=region,return_reason | MISSING | No reachable fallback groups, so the empty-group contract cannot be observed. | Implement; registered suite. |
| F3 | :102 | restrict entity | GET ?q=zephyr&entity=region | MISSING | `entity` cannot reach the handler (`70_search.sql:8` → 400). | Implement; registered suite. |
| F4 | :115 | per-group pagination | GET ?q=zephyr&entity=region&limit=1, &offset=1 | MISSING | Hardcoded `LIMIT 20` per CTE (`70_search.sql:28,37,45`) and `limit`/`offset` rejected at `:8`. | Implement; registered suite. |
| F5 | :138 | unknown entity | GET ?entity=nope | MISSING | Same as A11; live answer is 400, contract wants 404 naming the entity. | Implement; registered deny suite. |
| F6 | :147 | auth | GET no headers | COVERED | Same live path as A13: `.Admin` admission at `admin/operations.blood:917` gating `shop.api_get_search` (`native/admin/ops/70_search.sql:1`, arm `native/sql/91_admin.sql:502`), asserted at `native/admin/ops/search.blood:5-6` (alice and unknown → 403). `p06_read_checks.blood:16` is void. The fallback entities the other F rows need are still absent, so only the auth declaration is covered. | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster G — RBAC — search-rbac.spec.ts

Re-judged twice. The generic gate **is** live and wraps these routes, so these rows are not failing because
"Blood-layer enforcement is unwired": `10_authorization_gate.sql` redefines `shop.admin_request` from the
`EXECUTE format($p01wrap$CREATE OR REPLACE FUNCTION shop.admin_request(t text, who text,` block and splices
`IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'; END IF;` ahead of the dispatch body, covering
every arm including 521/540/541/1060/1061/1062, and the `native/admin/*/*.sql` glob in
`install_commerce_schema` loads the directory (`lane-rbac-admin/` is not a `p[0-9][0-9]_*` path). They stay
MISSING for a narrower reason: no p06 route is enrolled in the policy table. The only
`INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES` in the package is
`native/admin/lane-rbac-admin/00_policy_map.sql`, and its VALUES rows cover routes 170, 512, 544, 862, 863,
1125, 1126, 1127 — so `shop.p01_refused` short-circuits on its `IF NOT denied THEN` branch and returns false
for all six. The nine rows were also citing `p06_sql_policy.sql`, which lives only under
`guides/parity/p06_search/prototype/` and is referenced by no loader, no `native/install.sh` glob and no
suite. Independently, the live admin search handler performs no per-entity readability filtering at all
(`70_search.sql` is one flat query).

Rev 3's second ground — that the actors in `storefront/auth.blood` carry only a boolean `admin` flag, so an
index-manager versus product-reader actor "cannot be constructed" — **is obsolete** and no longer supports any
row here. `native/admin/lane-rbac-admin/00_policy_map.sql` now seats a fourth subject through the
`('demo', 'wide', 'role_wide_operator')` VALUES row, defining the role as "Every operation on every governed
resource, but never the wildcard pair", and `storefront/auth.blood` binds it to a genuine admin:
`"Bearer wide" => .Some(admin.identity.Actor { tenant: "demo", subject: "wide", admin: true })`. That actor
clears the `.Admin` tier and is still refused by policy: `native/admin/ops/wfwrite.blood` asserts
`let _ = call("wide", .Post, "$flow/run", 403, start)?`, reached from the `ops_wfwrite()?` step of `ops_study()`
in `native/admin/ops/study.blood` — the same executed chain rev 3 already accepted for `ops_search` and
`ops_index`. An authenticated admin that a policy refuses **is** constructible today, so each G deny row below
is re-grounded on the one obstacle that survives: the absent `rbac_route_policy` row for its route. What has
**not** been observed is `wide` being driven against `/admin/search` or the index routes — no run of the native
lane was executed for this revision, so the rows record the enrollment gap, not a measured 200.

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| G1 | :144 | groups limited to readable indexed entities | GET /admin/search as product reader | MISSING | No role filtering in `70_search.sql` (span `:1-54`); admission is blanket `.Admin` (`admin/operations.blood:917`), which is membership not permission. The generic gate is live but skips route 521: the only `rbac_route_policy` INSERT in the package is `native/admin/lane-rbac-admin/00_policy_map.sql` (`INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES`), whose rows enroll only routes 170/512/544/862/863/1125/1126/1127, so `p01_refused` returns false on its `IF NOT denied THEN` branch. | Implement a readable-entity policy into the live handler and enroll route 521; a refused `admin: true` subject is already available to drive it (`role_wide_operator`); registered suite. |
| G2 | :150 | index checked by entity not name | GET ?entity[]=customer_directory | MISSING | `entity` rejected at `70_search.sql:8`; no customer_directory mapping in loaded SQL, and no policy row for 521 to check against. | Implement; registered suite. |
| G3 | :159 | requested-but-unreadable dropped silently | GET entity[]=order&customer&product&price_list | MISSING | No request/readable intersection exists in the live handler, and there is no readable-grant set to intersect: The generic gate is live but skips route 521: the only `rbac_route_policy` INSERT in the package is `native/admin/lane-rbac-admin/00_policy_map.sql` (`INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES`), whose rows enroll only routes 170/512/544/862/863/1125/1126/1127, so `p01_refused` returns false on its `IF NOT denied THEN` branch. | Implement; registered suite. |
| G4 | :168 | graph-fallback entities kept when readable | Same query as price_list reader | MISSING | No fallback registry in the loaded spans, and the readability half has nothing to read: The generic gate is live but skips route 521: the only `rbac_route_policy` INSERT in the package is `native/admin/lane-rbac-admin/00_policy_map.sql` (`INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES`), whose rows enroll only routes 170/512/544/862/863/1125/1126/1127, so `p01_refused` returns false on its `IF NOT denied THEN` branch. | Implement; registered suite. |
| G5 | :177 | super admin gets every group | Same query, adminHeaders | MISSING | Live handler always returns the same three flat keys regardless of role; no request-order concept. `admin/jobs/indexread.blood:5` is the only role-aware resolver and it is a boolean `actor.admin` check, unmounted natively (`run.sh:130`). | Implement; registered suite. |
| G6 | :186 | no-roles actor: 200 empty, not 403 | GET ?q=anything | MISSING | Live behavior contradicts the contract: blanket `.Admin` admission returns 403 for a non-admin actor (asserted at `search.blood:5-6`), which is exactly what Medusa forbids here. | Replace the blanket gate with role-aware empty results; registered suite. |
| G7 | :198 | api-key entities checked against api_key policy | GET entity[]=publishable_api_key&secret_api_key | MISSING | No api-key entity mapping in any loaded SQL; `entity` rejected upstream at `70_search.sql:8`; The generic gate is live but skips route 521: the only `rbac_route_policy` INSERT in the package is `native/admin/lane-rbac-admin/00_policy_map.sql` (`INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES`), whose rows enroll only routes 170/512/544/862/863/1125/1126/1127, so `p01_refused` returns false on its `IF NOT denied THEN` branch. | Implement; registered suite. |
| G8 | :229 | index-manager role passes policies | GET list / POST reindex nope / DELETE nope | MISSING | `40_index.sql` spans `api_get_search_indexes`/`api_indexjobs_reindex`/`api_indexjobs_delete` contain no role check; the only 403 in the delete path is the empty-tenant guard. Routes 540/541/1060/1061 carry no row in the only `INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES` in the package (`native/admin/lane-rbac-admin/00_policy_map.sql`), so the live `IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'; END IF;` guard never refuses them. The `.Extended(.Indexread)` tier on `.GetSearchIndexes`/`.GetIndexDetails` in `admin/operations.blood` is unmounted natively: the native regime copies `native/storage.blood` over it in `run.sh`, and that file declares no `.Extended` resolvers. | Implement role-scoped index policies; registered suite. |
| G9 | :236 | 403 for under-privileged actors (3 cases) | GET list / POST reindex / DELETE as product reader, updater, no-roles | MISSING | **Reason replaced; status unchanged.** Rev 3 held this MISSING partly because an under-privileged admin was thought unconstructible — that is obsolete. Such a subject exists: `storefront/auth.blood` binds `"Bearer wide" => .Some(admin.identity.Actor { tenant: "demo", subject: "wide", admin: true })`, seated by the `('demo', 'wide', 'role_wide_operator')` VALUES row in `native/admin/lane-rbac-admin/00_policy_map.sql` ("Every operation on every governed resource, but never the wildcard pair"), and `native/admin/ops/wfwrite.blood` asserts `let _ = call("wide", .Post, "$flow/run", 403, start)?` on the `ops_wfwrite()?` step of `ops_study()`. What still blocks the row is enrollment, not constructibility: none of routes 540/541/1060/1061 appears in the only `INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES` in the package, so no actor is refused on them, and the blanket `.Admin` 403 fires only for the `admin: false` population (`"Bearer alice"`). | Enroll 540/541/1060/1061 in `rbac_route_policy` and drive a `wide`-style admin subject at the three index routes; registered suite. |

## Cluster H — Index Module admin (deprecated) — index/index.spec.ts

| # | Spec:line | Declaration | Method+path | Native status | Evidence | Still required |
|---|---|---|---|---|---|---|
| H1 | :37 | details with metadata | GET /admin/index/details | PARTIAL | Live `shop.api_get_index_details` (`40_index.sql:199`, arm `native/sql/91_admin.sql:504`) returns `{index:{name,provider,matching,documents,fields}}` for products only; Medusa expects `{metadata:[...]}` across 7 entities. Staged `index.blood:26-32` asserts the divergent shape. No registered suite. | Return the `metadata` array shape across entities; registered suite. |
| H2 | :89 | sync default strategy | POST /admin/index/sync {} | COVERED | Live `shop.api_indexjobs_sync` (`native/admin/ops/40_index.sql:147`, arm `native/sql/91_admin.sql:487`) defaults `mode` to `'full'` at `:149` and returns `{}` at `:157`; `native/admin/ops/index.blood:58,61` assert a populated and a bare body → 200 `{}`. `p06_write_checks.blood:82` is void. Caveat carried from B5: sync accepts unknown fields (`40_index.sql:151-153`), unlike reindex. | no executed proof (suite not listed in upstream/confirmed.txt); align sync strictness with reindex. |
| H3 | :99 | sync full | POST {strategy:"full"} | COVERED | `'full'` accepted at `native/admin/ops/40_index.sql:153`, build performed at `:156`, `{}` returned at `:157`; `native/admin/ops/index.blood:58` asserts `{"strategy":"full",...}` → 200 `{}` and `:85-88` proves the rebuild actually moved documents. `p06_write_checks.blood:87` is void. | no executed proof (suite not listed in upstream/confirmed.txt) |
| H4 | :109 | sync reset | POST {strategy:"reset"} | COVERED | Same acceptance branch at `native/admin/ops/40_index.sql:153`; `ops_index_build` takes its reset path at `40_index.sql:70`, and `native/admin/ops/index.blood:114` asserts reset → 200 with `:115` proving history is retained rather than truncated. `p06_write_checks.blood:92` is void. | no executed proof (suite not listed in upstream/confirmed.txt) |
| H5 | :119 | invalid strategy rejected | POST {strategy:"invalid"} | COVERED | `native/admin/ops/40_index.sql:153-154` rejects any strategy outside `full`/`reset` with 400, plus a type guard at `:152`; `native/admin/ops/index.blood:52-54` asserts `{"strategy":"partial"}`, `{"strategy":["full"]}`, `{"strategy":7}` and `[]` → 400. `p06_write_checks.blood:97` and `p06_deny_checks.blood:84` are void. | no executed proof (suite not listed in upstream/confirmed.txt) |
| H6 | :127 | sync reflects in metadata status | TRUNCATE + POST sync(full) + GET details | MISSING | No observable pending/processing transition: `api_get_index_details` computes live counts and never reads a status column (`40_index.sql:199-213`). | Persist and expose index status; registered suite. |
| H7 | :153 | reset clears data | TRUNCATE + POST {strategy:"reset"} + GET details | MISSING | Same — no status to report after reset. | Implement; registered suite. |

---

## Summary counts

| Cluster | Decl | COVERED | PARTIAL | MISSING |
|---|---|---|---|---|
| A (admin search) | 13 | 2 | 3 | 8 |
| B (index admin) | 11 | 4 | 5 | 2 |
| C (store search) | 16 | 0 | 6 | 10 |
| D (ingestion) | 3 | 0 | 0 | 3 |
| E (hydration) | 3 | 0 | 0 | 3 |
| F (graph fallback) | 6 | 1 | 0 | 5 |
| G (RBAC) | 9 | 0 | 0 | 9 |
| H (index module) | 7 | 4 | 1 | 2 |
| **Total** | **68** | **11** | **15** | **42** |

Against the pre-audit ledger: the COVERED set is **unchanged at 11 rows** — A12, A13, B2, B4, B5, B8,
F6 and H2-H5 all survived, because each has a loaded handler behind a real dispatch arm and behaviour
the live SQL actually performs. The footer's claim of 13 was an arithmetic error: the body only ever
marked 11, and cluster B was counted 6 COVERED / 4 PARTIAL when it reads 4 COVERED / 6 PARTIAL.

What moved is **32 rows from PARTIAL to MISSING**, dropping PARTIAL from 45 to 15: A 7 rows (A4-A7,
A9-A11), B 1 (B10), C 10, F 5 (F1-F5), G 9 (G1-G9). Their common defect is that the contract-
satisfying behaviour lived only in a void `p06_*_checks.blood` line or in `prototype/p06_sql_*.sql`,
which no loader references. Every restored or retained row now carries the genuine loaded citation in
its Evidence cell, including on MISSING rows where the route itself is live (A4, A6, A7, B10, G6) so
the handler map survives the deflation.

**Registration backlog: 26 rows (11 COVERED + 15 PARTIAL) have a live handler and no executed proof.**
The *no executed proof (suite not listed in upstream/confirmed.txt)* marker is on the 11 COVERED rows; the 15
PARTIAL rows state the same gap as *No registered suite.* in Evidence. Checked per row against all 103 suite
manifests under `upstream/parity/` by `(spec file, spec line)`, the executed-proof gap splits as **68 rows with
no suite authored / 0 authored-but-unregistered / 0 registered / 0 blocked-duplicate / 0 registered-but-
outside-ranges** — none of the seven files this ledger is keyed to is ranged by any manifest, and all 68 rows
additionally sit **outside the lane universe** (`universe.tsv` gives `p06_search` the two `product-category`
specs and `product/admin/product-sku-search.spec.ts`, 52 declarations, scored **50 of 52** by
`node upstream/check.mjs /tmp/medusa-ref --gaps`, exit 0 — the highest lane ratio in the tree). Rev 3's
conclusion that the lane gap is a suite-authoring job is therefore wrong twice over: on the lane axis
`search-admin-ordering` already exists and was observed to close it single-handedly — symlinking `upstream/` and
`admin/` into a scratch tree outside the repo and appending that one name to the copied `confirmed.txt` gave
`p06_search 52 of 52 confirmed declarations`, exit 0 — while `search-store-categories`
can never be registered as written because all 11 of its range starts duplicate `sources.json`
(`Duplicate case …product-category/store/product-category.spec.ts#130`, exit 1). Neither reaches these 68 rows:
both suites drive `/admin/product-categories`, not a p06 search route, so the row backlog really does need seven
new `run.test.mjs` files. A further 36 MISSING rows sit on routes that do dispatch live (A3-A7, A9-A11, B10-B11,
C1/C3/C4/C7/C10/C11/C13-C16, F1-F5, G1-G9, H6-H7 — recomputed from the row cells, and equal to 42 MISSING minus
D1-D3 and E1-E3) and need implementation before they are registerable; only those six have no reachable handler
at all. Two of the 36 are cheaper than they look: C1 and C16 need a route binding, not new logic, because
`admin/catalog/discovery.blood` already implements the contract on the discarded legacy path.

Steer-2 re-judgement left **every status in this file where rev 2 put it** — 11 / 15 / 42, same COVERED
set — and changed the *reasons*, and rev 4 changes reasons again without moving a status. RBAC enforcement is
live and generic and was wrongly described as unwired; the nine G rows stay MISSING because no p06 route is
enrolled in `rbac_route_policy` — the only `INSERT INTO public.rbac_route_policy (route, grant_resource,
grant_action, when_key) VALUES` in the package governs 170/512/544/862/863/1125/1126/1127 — and **not** because
an under-privileged admin cannot be built: `00_policy_map.sql` seats `('demo', 'wide', 'role_wide_operator')`,
`storefront/auth.blood` gives it `"Bearer wide" => … admin: true`, and `native/admin/ops/wfwrite.blood` already
asserts `call("wide", .Post, "$flow/run", 403, start)` on the executed `ops_study()` chain. Every retained
`file:line` was re-resolved against its enclosing function span and all landed inside the function
attributed; the only out-of-span citations are the two deliberate `10_catalog.sql:407` negations on C1 and
C14.
