# P20 Catalog: Declaration Ledger

One row per upstream Medusa 2.25.6 declaration.
Sources: `/tmp/medusa-ref/integration-tests/http/__tests__` (spec files).
Evidence: files under `examples/commerce/native/` (SQL and Blood).

**Totals**: 114 declarations, 100 COVERED, 14 PARTIAL, 0 MISSING. Executed registered-suite proof
exists for 32 rows; **82 rows have a live handler but no executed proof** (44 registration, 38 authoring).

---

## Audit note

The prior revision of this file reported 111 COVERED / 3 PARTIAL / 0 MISSING. Its **status column
is void as evidence** and has been re-derived row by row. What was wrong, and what survived:

**1. No row was ever backed by an executed test.** 112 rows cited
`p20_read_checks.blood`, `p20_write_checks.blood` or `p20_deny_checks.blood`, and the 2 PARTIAL
rows cited `p20_sql_policy_wire.blood`. None exists: `find native -name '*_checks.blood'` returns
nothing. `native/admin/p20_catalog/study.blood`, named by old Blocker 3 as the place to add the
calls, also does not exist. Every phantom test citation has been deleted and replaced with the
loaded handler and dispatch arm that I opened and read. **Those handler citations were largely
real**, which is why the row-level verdicts changed far less than the totals did: the inflation was
in the claim of verification, not in the map of what exists.

**2. `native/admin/p20_catalog/` is never installed, so 15 rows cited inert code.**
`install_commerce_schema` (`native/install.sh`) loads `native/admin/*/*.sql` but skips
`native/admin/p[0-9][0-9]_*` except `p13_inventory` and `p19_workflow`; `p20_catalog` matches the
skip. The functions `shop.p20_api_admin_option_list`, `..._option_detail`,
`..._store_option_list`, `..._store_option_detail`, `..._store_option_list_locale`,
`..._store_option_detail_locale` and `shop.p20_catalog_option_revise` have **no loaded definition
and no dispatch arm** in `native/sql/91_admin.sql` or `native/sql/90_request.sql`. Corroborated
in-repo by `native/admin/lane-catalog-admin/lane_catalog_admin.sql:54-56`: "nothing in
native/admin/p20_catalog is loaded and no claim here depends on it." In every such row I substituted
the **installed** handler that actually serves the route, so the implementation map is preserved.
Nothing is MISSING as a result: all 114 routes have a reachable live handler.

**3. Executed proof is a separate axis, and it was checked per row against `ranges.json`, not per
suite name.** A registered suite is not proof for a given row: only the rows whose upstream line falls
inside that suite's pinned ranges are proven. Counting all 114 rows this way gives four states:

| State | Rows | What it means |
|---|---:|---|
| Proven — registered suite, line inside its ranges | **32** | all via `product-category` (admin) |
| Registered suite exists, line **outside** its ranges | **0** | none in this lane |
| Suite **authored and pinning the line**, but absent from `confirmed.txt` | **44** | registration only |
| **No suite authored** for the spec at all | **38** | authoring |

The 32 are `product-category/admin`: `run.test.mjs` loops `directories()`, so identical pinned bodies
run against both servers, and `ranges.json` pins 33 lines of
`product-category/admin/product-category.spec.ts` — 32 match rows here (L934-968 is pinned but absent
from this ledger). Every pin names the **admin** spec, so it substantiates no store row.

The 44 split six ways, each an existing `upstream/parity/<suite>/ranges.json` that already pins the
row: `catalog-store-collection` 6 (C2), `catalog-store-tag` 9 (C6), `catalog-store-type` 8 (C8),
`catalog-store-variant` 8 (C9), `search-store-categories` 11 (C4) and `search-admin-ordering` 2 (C3
L766/L779). Note that last one: the two ordering rows are **not** missing pins as this file first
claimed — `search-admin-ordering/ranges.json` pins exactly `766-777` and `779-790`. They need
registration, not authoring.

The 38 have no parity suite anywhere in `upstream/parity/`: `collection/admin` 10, `product-tag/admin`
3, `product-type/admin` 4, `product-option` 18, `option-translation` 3. `product-catalog` pins
`product/admin/product.spec.ts`, not any spec here. `upstream/check.mjs:146` folds a suite into
confirmed coverage only once listed, and `:76` records that candidates stay out "until both servers
pass". Where proof is absent the row carries: *no executed proof (suite not listed in
upstream/confirmed.txt)*.

**3b. Citations were re-verified by containment, not file existence.** For every `file:line` kept
above, the named function's `CREATE FUNCTION shop.<name>` line and its closing `$$;` were located and
the cited line checked to fall between them. Result: **35 of 35 definition-line claims land exactly on
the `CREATE FUNCTION` line** (the pre-audit +6 offset in `taxonomy.sql` and the ~+23 drift in
`65_taxonomy.sql` are gone), and no kept citation points into a different function than the row is
about. This pass did catch three of my own errors of the p16 kind — right function, wrong statement —
now corrected: `taxonomy_get`'s two `reject(404)` calls are at `65_taxonomy.sql:131,134` (not
`:129,133`, which are the DECLARE block), `option_get`'s no-match reject is `69_support.sql:94` (not
`:95`, which is `RETURN result;`), and the `BC427` raise is `options.sql:424` (not `:425-426`, which
is `END IF;`). Also re-pointed: `option_rows`' document literal is `69_support.sql:63-65`, not the
signature at `:60-62`.

**3c. RBAC enforcement is live and generic, but guards none of this lane.** Verified:
`native/admin/lane-rbac-admin/10_authorization_gate.sql:95` does `CREATE OR REPLACE FUNCTION
shop.admin_request(...)` and splices `IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'`
at `:101` around the original body, so it wraps the dispatcher and covers all admin arms; the directory
is not a `p[0-9][0-9]_*` name so the `native/admin/*/*.sql` glob loads it. No row in this ledger is an
authz declaration, so no status changes. One factual record for the RBAC lane: `rbac_route_policy` in
`native/admin/lane-rbac-admin/00_policy_map.sql:69-90` carries rows only for routes
170/512/862/863/544/1125/1126/1127, and `shop.p01_refused`
(`10_authorization_gate.sql:33`) begins with
`SELECT EXISTS (... WHERE guarded.route = ...) ; IF NOT denied THEN RETURN false`, i.e. an unmapped
route is **never refused**. None of this lane's routes (149/152, 393-406, 516/517, 920/921, 980-985)
appears, so catalog admin writes are currently ungated. That is not a defect in these 114 rows — no
declaration here asserts a 403 — but it means the gate cannot be cited as evidence for this lane, and
the deny rows below are input-validation denials (`shop.reject(400/404/409)` and `BC426`/`BC427`), not
authorization denials.

**4. Two old blockers were stale in opposite directions.**
- Old Blocker 1 claimed routes 516/517 needed wiring and that `shop.api_get_product_options`
  returns `{id, values}` without `title`/`is_exclusive`. Both false. The routes are already wired
  (`native/sql/91_admin.sql:141-142`), and the admin handlers do emit the fields
  (`native/admin/catalog/options.sql:134-135,140`; `options.sql:157` calls
  `catalog_option_read(t, rid, true)`).
- Old Blocker 4 claimed global-to-exclusive changes are "silently allowed". Also false:
  `shop.catalog_option_revise` raises `Cannot change product option: % from global to exclusive.`
  with `ERRCODE 'BC426'` at `native/admin/catalog/options.sql:436-438`, mapped to HTTP 400 by
  `native/sql/91_admin.sql:528` and `admin/server.blood:429-430`. Patch 4 is unnecessary.
- The shape gap the old file mislocated **is** real, but on the **store** side only. See 6 below.

**5. Citation arithmetic was poor; corrected throughout.** `taxonomy.sql` cites sat at a constant
+6 (on the `LANGUAGE sql ... AS $$` line, not the signature). `65_taxonomy.sql` store cites were
~+23 off and landed in a *neighbouring* function's body (`:232` labelled `collection_get` falls
inside `type_list`; `:253` labelled `type_list` is past the last function, on an `INSERT`).
`native/sql/62_variants.sql` is **104 lines**, so the `:139`, `:147` and `:110-126` cites do not
exist. `shop.channel_allows` was cited at `65_taxonomy.sql:76`, which is `$$;`; it is defined at
`native/sql/02_scope.sql:32`.

**6. New defect found while reading — `external_id` filtering is dead on every taxonomy list.**
`native/admin/catalog/taxonomy.sql:348` rejects the request outright:

    IF options - allowed <> '{}'::jsonb OR options ?& ARRAY['external_id','external_id[]']

so any `GET /admin/collections?external_id=` (and the tag and type equivalents) returns **400**
before the filter at `taxonomy.sql:365` (`external ? entry.external_id`) can run — even though
`external_id` is listed in `allowed` at `:341`. The store side repeats it:
`native/sql/65_taxonomy.sql:157` guards
`OR (body ?& ARRAY['external_id','external_id[]'])` against the filter at `:172`. This is native
being **stricter** than upstream, so those seven rows cannot be COVERED, and any future suite would
fail them rather than reveal them. One-line guard removals in both files.

**7. Store product options remain genuinely incomplete.** `shop.option_rows`
(`native/sql/69_support.sql:60`, object literal at `:63-65`) builds only
`jsonb_build_object('id', o.id, 'values', ...)` — no `title`, no `is_exclusive` — and `shop.option_list` (`:78`) is a bare aggregate applying no `q` and
no `is_exclusive` filter. `native/sql/90_request.sql` has no `locale` arm for options (its only
locale arm is `locale_list` at `:116`) and no mechanism moves `x-medusa-locale` into the body JSON.

**8. Lane scope.** `upstream/universe.tsv` assigns `p20_catalog` 10 specs totalling 70 declarations:
collection admin/store (10/6), product-tag admin/store (3/9), product-type admin/store (4/8),
product-variant store (8), product-export (6), product-import (8), product-imports (8).
`product-category/admin` and `product-category/store` belong to lane **p06_search**
(`universe.tsv:46-47`), and no `product-option` or `option-translation` spec has a universe entry
at all. So 66 of the 114 rows here are outside this lane, and 22 in-lane declarations
(export/import/imports) are not listed here. The harness's own figure is
`p20_catalog 48 of 70 confirmed declarations`. Treated as a labelling issue, not a correctness one:
the rows are graded on their own evidence, and the lane column in the summary records the mismatch.

The status-definition line above is left exactly as HEAD wrote it; the reasoning for how each row
was judged is confined to this note.

---

## Cluster 1: Admin Collections (10 declarations)

Handlers load from `native/admin/catalog/taxonomy.sql`; arms are in `native/sql/91_admin.sql`.
`shop.admin_taxonomy_page` (`taxonomy.sql:332`) implements the `q` and `title` filters
(`:366-367`, `title` admitted only for `kind = 'collection'` at `:341-342`).

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| collection/admin L85 | creates a collection | POST /admin/collections | COVERED | `native/admin/catalog/taxonomy.sql:512` (`shop.api_taxonomy_createcollection` → `admin_taxonomy_write`, `:379`, insert at `:410-413`), arm `native/sql/91_admin.sql:64` (route 152) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L110 | lists collections | GET /admin/collections | COVERED | `taxonomy.sql:517` (`shop.api_get_collections` → `admin_taxonomy_page`, `:332`), arm `91_admin.sql:114` (route 393) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L151 | filters collections by title | GET /admin/collections?title= | COVERED | `taxonomy.sql:341-342,367` (`title_filter` on `entry.label`), reached via route 393 | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L175 | filters by external_id | GET /admin/collections?external_id= | PARTIAL | `taxonomy.sql:340,365` computes the filter but the guard at **`taxonomy.sql:348`** returns 400 for any `external_id` key first; arm `91_admin.sql:114` | Drop the `options ?& ARRAY['external_id','external_id[]']` term at `:348`, then no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L202 | updates a collection | POST /admin/collections/:id | COVERED | `taxonomy.sql:527` (`shop.api_post_collections_one` → `admin_taxonomy_write` with rid, update at `:414-418`), arm `91_admin.sql:116` (route 395) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L228 | deletes a collection | DELETE /admin/collections/:id | COVERED | `taxonomy.sql:532` (`shop.api_delete_collections_one` → `admin_taxonomy_remove`, `:451`, collection branch `:470+`), arm `91_admin.sql:117` (route 396) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L242 | gets collection | GET /admin/collections/:id | COVERED | `taxonomy.sql:522` (`shop.api_get_collections_one` → `admin_taxonomy_detail`, `:312`), arm `91_admin.sql:115` (route 394) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`). Note `:325-327` returns `{}` rather than 404 for an unknown collection |
| collection/admin L260 | adds products to collection | POST /admin/collections/:id/products | COVERED | `native/admin/catalog/groups.sql:114` (`shop.api_productgroups_collection_products` → `catalog_groups_change`, `:22`; `added` at `:41`, link update at `:76-80`), arm `91_admin.sql:76` (route 920) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L287 | update retains products | POST /admin/collections/:id then GET *products | COVERED | `taxonomy.sql:414-418` updates only `title`/`handle`/`external_id`, never the link; `options.sql`-style link loss cannot occur. Expansion path `groups.sql:37-38` admits `fields=*products` | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |
| collection/admin L335 | removes products from collection | POST /admin/collections/:id/products (remove) | COVERED | `groups.sql:42` (`removed`) and `:76,85` removal branch, arm `91_admin.sql:76` | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `collection/admin/`) |

## Cluster 2: Store Collections (6 declarations)

Handlers load from `native/sql/65_taxonomy.sql`; arms are the `WHEN '<action>'` cases in
`native/sql/90_request.sql`. `upstream/parity/catalog-store-collection/` exists but is not in
`confirmed.txt`.

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| collection/store L72 | gets collection | GET /store/collections/:id | COVERED | `65_taxonomy.sql:209` (`shop.collection_get` → `taxonomy_get`, `:125`), arm `90_request.sql:97` | no executed proof (suite not listed in upstream/confirmed.txt) |
| collection/store L90 | lists by external_id | GET /store/collections?external_id= | PARTIAL | `65_taxonomy.sql:148,172` compute the filter but the guard at **`65_taxonomy.sql:157`** rejects 400 first; arm `90_request.sql:96` | Drop the `body ?& ARRAY['external_id','external_id[]']` term at `:157`, then no executed proof (suite not listed in upstream/confirmed.txt) |
| collection/store L111 | lists collections | GET /store/collections | COVERED | `65_taxonomy.sql:202` (`shop.collection_list` → `taxonomy_list`, `:140`), arm `90_request.sql:96` | no executed proof (suite not listed in upstream/confirmed.txt) |
| collection/store L182 | unpublished products excluded (detail) | GET /store/collections/:id?fields=products | COVERED | `65_taxonomy.sql:51` (`shop.taxonomy_products`; `p.status = 'published'` at `:75`), arm `90_request.sql:97` | no executed proof (suite not listed in upstream/confirmed.txt) |
| collection/store L196 | unpublished products excluded (list) | GET /store/collections?fields=products | COVERED | `65_taxonomy.sql:51`, arm `90_request.sql:96` | no executed proof (suite not listed in upstream/confirmed.txt) |
| collection/store L210 | PK channel scope | GET /store/collections/:id?fields=*products | COVERED | `native/sql/02_scope.sql:32` (`shop.channel_allows`, `shop.channels` membership test), called from `65_taxonomy.sql:75` | no executed proof (suite not listed in upstream/confirmed.txt). Old cite `65_taxonomy.sql:76` void — that line is `$$;` |

## Cluster 3: Admin Product Categories (34 declarations)

The only cluster with executed registered-suite proof. `shop.admin_taxonomy_category_page`
(`taxonomy.sql:44`) implements `q`, `handle`, `external_id`, `parent_category_id`, `is_internal`,
`is_active` and **`order`** at `:52-54` and `:101-107` (`sort_key` admitted from
`rank|name|handle|created_at|external_id|id`, `descending := left(ordering,1)='-'`), so the two
ordering declarations are live implementations even though no suite pins them.

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-category/admin L105 | get with descendants tree | GET /admin/product-categories/:id?include_descendants_tree=true | COVERED | `taxonomy.sql:547` (`shop.api_get_product_categories_one`), arm `91_admin.sql:119` (route 398); branch `taxonomy.sql:31`; executed: `upstream/parity/product-category/run.test.mjs` pin `105-143` | -- |
| product-category/admin L145 | get sorted children by rank | ...?include_descendants_tree=true | COVERED | `taxonomy.sql:36` (`ORDER BY child.rank, child.id`); executed pin `145-191` | -- |
| product-category/admin L193 | get metadata | GET /admin/product-categories/:id | COVERED | `taxonomy.sql:547`; row builder `taxonomy.sql:3` (`shop.admin_taxonomy_category_row`); executed pin `193-213` | -- |
| product-category/admin L297 | query by q | GET /admin/product-categories?q= | COVERED | `taxonomy.sql:542` (`shop.api_get_product_categories`), arm `91_admin.sql:118` (route 397) → `admin_taxonomy_category_page:48,94`; executed pin `297-361` | -- |
| product-category/admin L363 | empty q returns all | GET /admin/product-categories?q= | COVERED | `taxonomy.sql:48` (`nullif(btrim(...),'')` makes blank q mean no term); executed pin `363-371` | -- |
| product-category/admin L373 | list with children and parents | GET /admin/product-categories?limit=7 | COVERED | `taxonomy.sql:44` page builder, `:78-80` limit validation; executed pin `373-459` | -- |
| product-category/admin L461 | descendants tree | GET /admin/product-categories?include_descendants_tree=true | COVERED | `taxonomy.sql:31` (`shop.admin_taxonomy_category_branch`); executed pin `461-578` | -- |
| product-category/admin L580 | filter is_internal | GET /admin/product-categories?is_internal=true | COVERED | `taxonomy.sql:98`; executed pin `580-591` | -- |
| product-category/admin L593 | filter handle | GET /admin/product-categories?handle= | COVERED | `taxonomy.sql:95`; executed pin `593-604` | -- |
| product-category/admin L606 | handle + descendants tree | ...?handle=&include_descendants_tree=true | COVERED | `taxonomy.sql:95` + `:31`; executed pin `606-631` | -- |
| product-category/admin L633 | free text q filter | GET /admin/product-categories?q=men | COVERED | `taxonomy.sql:94` (`strpos(lower(...))`); executed pin `633-644` | -- |
| product-category/admin L646 | filter external_id | GET /admin/product-categories?external_id= | COVERED | `taxonomy.sql:96`; **no `external_id` guard on this path**, unlike `admin_taxonomy_page:348`; executed pin `646-657` | -- |
| product-category/admin L659 | filter parent_category_id | GET /admin/product-categories?parent_category_id= | COVERED | `taxonomy.sql:97` (`IS NOT DISTINCT FROM nullif(...,'null')`); executed pin `659-683` | -- |
| product-category/admin L685 | descendants tree from root | ...?parent_category_id=null&include_descendants_tree=true | COVERED | `taxonomy.sql:97` + `:31`; executed pin `685-734` | -- |
| product-category/admin L736 | ancestors tree | GET /admin/product-categories/:id?include_ancestors_tree=true | COVERED | `taxonomy.sql:13` (`shop.admin_taxonomy_category_ancestors`), assembled at `:139-141`; executed pin `736-764` | -- |
| product-category/admin L766 | order=name ascending | GET /admin/product-categories?order=name | COVERED | `taxonomy.sql:52-54` (`ordering`/`sort_key`/`descending`) applied at `:101-107`; arm route 397 | no executed proof (suite not listed in upstream/confirmed.txt) — `search-admin-ordering/ranges.json:1` already pins `766-777`, so this row needs **registration only**, not authoring |
| product-category/admin L779 | order=-name descending | GET /admin/product-categories?order=-name | COVERED | `taxonomy.sql:54` (`left(ordering,1)='-'`) and the `descending` arms at `:104-106` | no executed proof (suite not listed in upstream/confirmed.txt) — `search-admin-ordering/ranges.json:2` already pins `779-790`; registration only |
| product-category/admin L819 | create requires name | POST /admin/product-categories (empty body) | COVERED | `taxonomy.sql:537` (`shop.api_taxonomy_createcategory` → `admin_taxonomy_category_write`, `:179`; `OR (rid IS NULL AND name_value IS NULL)` at `:193` → 400), arm `91_admin.sql:63` (route 149); executed pin `819-826` | -- |
| product-category/admin L828 | creates category | POST /admin/product-categories | COVERED | `taxonomy.sql:537`, route 149; executed pin `828-862` | -- |
| product-category/admin L864 | creates with external_id | POST /admin/product-categories | COVERED | `taxonomy.sql:191` admits `external_id`; executed pin `864-900` | -- |
| product-category/admin L902 | creates with rank | POST /admin/product-categories | COVERED | `taxonomy.sql:186-187` (`placement`/`asked_rank`) + `admin_taxonomy_reindex`, `:155`; executed pin `902-932` | -- |
| product-category/admin L1036 | 404 for invalid ID | DELETE /admin/product-categories/:id | COVERED | `taxonomy.sql:557` (`shop.api_delete_product_categories_one` → `admin_taxonomy_remove`, `:451`; `reject(404)` at `:460`), arm `91_admin.sql:121` (route 400); executed pin `1036-1042` | -- |
| product-category/admin L1044 | refuses delete with children | DELETE /admin/product-categories/:id | COVERED | `taxonomy.sql:461-464` (`reject(409)` when a child exists); executed pin `1044-1057` | -- |
| product-category/admin L1059 | deletes category | DELETE /admin/product-categories/:id | COVERED | `taxonomy.sql:465-467` (link cleanup, soft delete); executed pin `1059-1078` | -- |
| product-category/admin L1080 | delete reorders siblings | DELETE /admin/product-categories/:id | COVERED | `taxonomy.sql:468` (`shop.admin_taxonomy_reindex(t, parent, rid, NULL)`), reindex body `:155-178`; executed pin `1080-1100` | -- |
| product-category/admin L1242 | negative rank rejected | POST /admin/product-categories/:id (rank:-1) | COVERED | `taxonomy.sql:552` (`shop.api_post_product_categories_one`), arm `91_admin.sql:120` (route 399); rank path `:155`; executed pin `1242-1255` | -- |
| product-category/admin L1257 | updates category | POST /admin/product-categories/:id | COVERED | `taxonomy.sql:552`, route 399; executed pin `1257-1288` | -- |
| product-category/admin L1290 | reparent returns children | POST /admin/product-categories/:id (parent_category_id) | COVERED | `taxonomy.sql:185` (`parent`), executed pin `1290-1331` | -- |
| product-category/admin L1333 | reparent rank = count+1 | POST /admin/product-categories/:id | COVERED | `taxonomy.sql:155` (`shop.admin_taxonomy_reindex`), placement at `:167`; executed pin `1333-1351` | -- |
| product-category/admin L1353 | reparent with explicit rank | POST /admin/product-categories/:id | COVERED | `taxonomy.sql:187` (`asked_rank`) + `:155`; executed pin `1353-1372` | -- |
| product-category/admin L1375 | rank-only update | POST /admin/product-categories/:id (rank:0) | COVERED | `taxonomy.sql:552` + `:155`; executed pin `1375-1392` | -- |
| product-category/admin L1394 | rank clamped to count | POST /admin/product-categories/:id (rank:99) | COVERED | `taxonomy.sql:155` clamp path; executed pin `1394-1410` | -- |
| product-category/admin L1412 | rank updates siblings | POST /admin/product-categories/:id (rank) | COVERED | `taxonomy.sql:167` (`row_number() OVER (ORDER BY c.rank, c.id)`); executed pin `1412-1449` | -- |
| product-category/admin L1466 | product-category batch link | POST /admin/product-categories/:id/products | COVERED | `groups.sql:119` (`shop.api_productgroups_category_products` → `catalog_groups_change`, `:22`), arm `91_admin.sql:77` (route 921); executed pin `1466-1508` | -- |

## Cluster 4: Store Product Categories (11 declarations)

`shop.category_list`/`category_get` (`65_taxonomy.sql:188,195`) delegate to `taxonomy_list` /
`taxonomy_get`, both read. `shop.visible_categories` (`65_taxonomy.sql:1`) enforces
`c.is_active AND NOT c.is_internal`, which is what the hidden-parent/child declarations need.

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-category/store L130 | returns external_id | GET /store/product-categories/:id | COVERED | `65_taxonomy.sql:195` → `taxonomy_get:125`; `external_id` carried by `taxonomy_rows:8` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L145 | filter external_id | GET /store/product-categories?external_id= | PARTIAL | filter computed at `65_taxonomy.sql:148,172` but **`65_taxonomy.sql:157`** rejects 400 first; arm `90_request.sql:94` | Drop the guard term at `:157`, then no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L168 | 404 missing category | GET /store/product-categories/pcat_doesnotexist | COVERED | `65_taxonomy.sql:131,134` (`reject(404)` for empty and unknown rid) | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L179 | 404 inactive/internal | GET /store/product-categories/:id | COVERED | `65_taxonomy.sql:1-6` (`shop.visible_categories`), reached through `taxonomy_rows:8` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L254 | hidden children excluded | GET /store/product-categories | COVERED | `65_taxonomy.sql:1-6` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L267 | hidden parent excluded | GET /store/product-categories | COVERED | `65_taxonomy.sql:1-6` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L280 | hidden children excluded (detail) | GET /store/product-categories/:id | COVERED | `65_taxonomy.sql:1-6` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L292 | hidden parent excluded (detail) | GET /store/product-categories/:id | COVERED | `65_taxonomy.sql:1-6` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L332 | unpublished products excluded | GET /store/product-categories/:id?fields=products | COVERED | `65_taxonomy.sql:51,75` (`shop.taxonomy_products`, `p.status = 'published'`) | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L356 | nested unpublished excluded | ...?fields=category_children.products | COVERED | `65_taxonomy.sql:51,75` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-category/store L391 | list unpublished excluded | GET /store/product-categories?fields=products | COVERED | `65_taxonomy.sql:51,75` | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster 5: Admin Product Tags (3 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-tag/admin L44 | lists tags | GET /admin/product-tags | COVERED | `taxonomy.sql:567` (`shop.api_get_product_tags` → `admin_taxonomy_page(t,'tag',...)`, `:332`), arm `91_admin.sql:122` (route 401); default limit 20 for tags at `:357` | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-tag/admin/`) |
| product-tag/admin L61 | lists by q | GET /admin/product-tags?q= | COVERED | `taxonomy.sql:339,366` (`strpos(lower(entry.label), lower(term))`) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-tag/admin/`) |
| product-tag/admin L71 | lists by external_id | GET /admin/product-tags?external_id[]= | PARTIAL | `taxonomy.sql:340,365` filter unreachable behind the **`:348`** guard | Drop the guard term at `:348`, then no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-tag/admin/`) |

## Cluster 6: Store Product Tags (9 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-tag/store L69 | lists tags | GET /store/product-tags | COVERED | `65_taxonomy.sql:216` (`shop.tag_list` → `taxonomy_list:140`), arm `90_request.sql:98` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-tag/store L86 | lists by external_id | GET /store/product-tags?external_id= | PARTIAL | filter at `65_taxonomy.sql:172` behind the **`:157`** guard | Drop the guard term at `:157`, then no executed proof (suite not listed in upstream/confirmed.txt) |
| product-tag/store L104 | lists by q | GET /store/product-tags?q= | COVERED | `65_taxonomy.sql:149,173` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-tag/store L165 | unpublished products excluded | GET /store/product-tags | COVERED | `65_taxonomy.sql:51,75` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-tag/store L176 | explicit fields unpublished | GET /store/product-tags?fields=products | COVERED | `65_taxonomy.sql:78` (`shop.taxonomy_fields`) + `:51` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-tag/store L189 | tag with all products unpublished | GET /store/product-tags | COVERED | `65_taxonomy.sql:57` (tag link via `product_tags`) then `:75` published filter yields an empty product array, not a dropped tag | no executed proof (suite not listed in upstream/confirmed.txt). Also seed-dependent: needs a product with draft status only |
| product-tag/store L199 | no draft variant SKU exposed | GET /store/product-tags?fields=products.variants | COVERED | `65_taxonomy.sql:69-73` (`products.variants.sku` projection) inside the published-filtered aggregate | no executed proof (suite not listed in upstream/confirmed.txt). Seed-dependent |
| product-tag/store L214 | PK channel scope (detail) | GET /store/product-tags/:id?fields=*products | COVERED | `02_scope.sql:32` (`shop.channel_allows`) called at `65_taxonomy.sql:75` | no executed proof (suite not listed in upstream/confirmed.txt). Old cite `65_taxonomy.sql:76` void |
| product-tag/store L243 | unpublished excluded (detail) | GET /store/product-tags/:id?fields=products | COVERED | `65_taxonomy.sql:51,75`, arm `90_request.sql:98` | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster 7: Admin Product Types (4 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-type/admin L44 | lists types | GET /admin/product-types | COVERED | `taxonomy.sql:592` (`shop.api_get_product_types` → `admin_taxonomy_page(t,'type',...)`), arm `91_admin.sql:126` (route 405) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-type/admin/`) |
| product-type/admin L70 | lists by external_id | GET /admin/product-types?external_id= | PARTIAL | `taxonomy.sql:340,365` behind the **`:348`** guard | Drop the guard term at `:348`, then no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-type/admin/`) |
| product-type/admin L88 | lists by q | GET /admin/product-types?q= | COVERED | `taxonomy.sql:339,366` | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-type/admin/`) |
| product-type/admin L110 | gets type | GET /admin/product-types/:id | COVERED | `taxonomy.sql:597` (`shop.api_get_product_types_one` → `admin_taxonomy_detail:312`; the `fields` guard at `:318` is collection-only), arm `91_admin.sql:127` (route 406) | no executed proof (no suite authored: no `upstream/parity/*` ranges entry for `product-type/admin/`) |

## Cluster 8: Store Product Types (8 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-type/store L69 | lists types | GET /store/product-types | COVERED | `65_taxonomy.sql:230` (`shop.type_list` → `taxonomy_list:140`), arm `90_request.sql:100` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-type/store L86 | lists by external_id | GET /store/product-types?external_id= | PARTIAL | filter at `:172` behind the **`:157`** guard | Drop the guard term at `:157`, then no executed proof (suite not listed in upstream/confirmed.txt) |
| product-type/store L104 | lists by q | GET /store/product-types?q= | COVERED | `65_taxonomy.sql:149,173` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-type/store L165 | unpublished products excluded | GET /store/product-types | COVERED | `65_taxonomy.sql:51,75` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-type/store L176 | explicit fields unpublished | GET /store/product-types?fields=products | COVERED | `65_taxonomy.sql:78` (`shop.taxonomy_fields`) + `:51` | no executed proof (suite not listed in upstream/confirmed.txt) |
| product-type/store L189 | type with all products unpublished | GET /store/product-types | COVERED | `65_taxonomy.sql:61` (`kind = 'type' AND type_id = group_id`) then `:75` | no executed proof (suite not listed in upstream/confirmed.txt). Seed-dependent |
| product-type/store L201 | PK channel scope (detail) | GET /store/product-types/:id?fields=*products | COVERED | `02_scope.sql:32` via `65_taxonomy.sql:75` | no executed proof (suite not listed in upstream/confirmed.txt). Old cite `65_taxonomy.sql:76` void |
| product-type/store L230 | unpublished excluded (detail) | GET /store/product-types/:id?fields=products | COVERED | `65_taxonomy.sql:51,75`, arm `90_request.sql:100` | no executed proof (suite not listed in upstream/confirmed.txt) |

## Cluster 9: Store Product Variants (8 declarations)

Handlers load from `native/sql/62_variants.sql` (**104 lines** — the old `:139`, `:147` and
`:110-126` cites were out of range). Channel scoping is in `native/sql/10_catalog.sql:1`
(`shop.requested_channel`), which returns 400 for a malformed or multi-valued selection and raises
`SQLSTATE 'BC422'` when the channel is outside the publishable key;
`native/sql/90_request.sql:140` maps `BC422` to `channel_scope` and
`admin/server.blood:202` turns that into `invalid_data` (400).

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-variant/store L143 | list scoped to PK channel | GET /store/product-variants | COVERED | `62_variants.sql:84` (`shop.variant_list`), arm `90_request.sql:85`; scope via `:101` `shop.requested_channel` and `02_scope.sql:32`. Old cite `:147` out of range | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L162 | override sales channel within PK | GET /store/product-variants?sales_channel_id[]= | COVERED | `62_variants.sql:87` (`named`), `10_catalog.sql:4,12` returns `shop.pid(t,channel)` used as `chosen` at `62_variants.sql:24`. Old cite `:98-108` partly out of range | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L184 | 400 for SC outside PK | GET /store/product-variants?sales_channel_id[]= | COVERED | `10_catalog.sql:9-10` (`RAISE SQLSTATE 'BC422'`) → `90_request.sql:140` → `admin/server.blood:202`; plus `62_variants.sql:97-99` for the multi-channel case | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L246 | gets variant in PK scope | GET /store/product-variants/:id | COVERED | `62_variants.sql:63` (`shop.variant_get` → `variant_rows`, `:24`), arm `90_request.sql:86`. Old cite `:139` out of range | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L261 | 404 variant not in PK | GET /store/product-variants/:id | COVERED | `62_variants.sql:72` (`reject(404)` when `variant_rows` yields nothing) | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L272 | 404 nonexistent variant | GET /store/product-variants/not-real | COVERED | `62_variants.sql:70` (empty rid) and `:72` | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L283 | calculated_price with region | ...?region_id=&fields=calculated_price | COVERED | `62_variants.sql:73-81` (`shop.store_region` + `variant_base_price`, `jsonb_set` of `{variant,calculated_price}`). Old cite `:110-126` out of range | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |
| product-variant/store L303 | inventory_quantity scoped to PK | GET /store/product-variants?fields=+inventory_quantity | COVERED | `62_variants.sql:24` (`shop.variant_rows`) via `:13` (`shop.available_units`) and `:1-8` channel-filtered locations | no executed proof (`catalog-store-variant` not listed in upstream/confirmed.txt) |

## Cluster 10: Product Options (18 declarations)

No `product-option` spec appears in `upstream/universe.tsv`, and no parity suite exists for it.
Twelve rows cited unloaded `native/admin/p20_catalog/*.sql` handlers; each is replaced here by the
installed handler that actually serves the route, so nothing is lost from the implementation map.
Error contracts verified end to end: `options.sql:436-438` raises `BC426` → `91_admin.sql:528`
`option-invalid:` → `admin/server.blood:429-430` **400**; `options.sql:424` raises `BC427` →
`91_admin.sql:529` `option-missing:` → `admin/server.blood:432-433` **404**.

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-option L51 | admin list options | GET /admin/product-options | COVERED | `native/admin/catalog/options.sql:109` (`shop.api_get_product_options`), arm `native/sql/91_admin.sql:141` (route 516); projects `o.document` (which carries `title`/`is_exclusive`), with the `:134-135` fallback supplying `'title', NULL, 'is_exclusive', false` for value-only rows. Old cite `p20_sql_reads.sql:49` void (never installed) | no executed proof (no suite exists for the product-option spec) |
| product-option L78 | admin list by q | GET /admin/product-options?q= | COVERED | `options.sql:111` (`term := body->>'q'`), matched at `:138-139` | no executed proof (no suite exists for the product-option spec) |
| product-option L90 | admin list by is_exclusive | GET /admin/product-options?is_exclusive= | COVERED | `options.sql:112,140` | no executed proof (no suite exists for the product-option spec) |
| product-option L107 | create with ranks | POST /admin/product-options | COVERED | `options.sql:263` (`shop.api_optionbatch_create` → `catalog_option_create`, `:223`, insert at `:251-252`), arm `91_admin.sql:95` (route 980). Old cite `options.sql:178` was inside a different function | no executed proof (no suite exists for the product-option spec) |
| product-option L141 | invalid rank rejected | POST /admin/product-options (bad rank) | COVERED | `options.sql:200` (`shop.catalog_option_validate_ranks`), reached from `catalog_option_create`; `91_admin.sql:528` maps `BC426` to 400 for route 980 | no executed proof (no suite exists for the product-option spec) |
| product-option L163 | duplicate global title rejected | POST /admin/product-options | COVERED | `options.sql:243-247` raises `Product option "%" already exists.` with `ERRCODE 'BC426'` after the advisory lock at `:242`; documented in `native/admin/lane-catalog-admin/lane_catalog_admin.sql` | no executed proof (no suite exists for the product-option spec) |
| product-option L183 | exclusive can reuse global title | POST /admin/product-options | COVERED | `options.sql:243` guards the collision test with `IF NOT (body->>'is_exclusive')::boolean`, so exclusive options bypass it; `lane_catalog_admin.sql` warns against widening BC426 to exclusive options | no executed proof (no suite exists for the product-option spec) |
| product-option L208 | admin get option | GET /admin/product-options/:id | COVERED | `options.sql:157` (`shop.api_get_product_options_id` → `catalog_option_read(t, rid, true)`, `:64`, full-document merge at `:78-86`), arm `91_admin.sql:142` (route 517) | no executed proof (no suite exists for the product-option spec) |
| product-option L231 | update option | POST /admin/product-options/:id | COVERED | `options.sql:484` (`shop.api_option_change` → `catalog_option_revise`, `:407`), arm `91_admin.sql:91` (route 982). Secondary cite `p20_sql_validate.sql:12` void | no executed proof (no suite exists for the product-option spec) |
| product-option L263 | global-to-exclusive refused | POST /admin/product-options/:id | COVERED | `options.sql:436-438` raises `Cannot change product option: % from global to exclusive.` with `ERRCODE 'BC426'`; `91_admin.sql:528` covers route 982; `admin/server.blood:429-430` returns 400. **Old Blocker 4 was wrong** — no Patch 4 needed; the cited `p20_sql_validate.sql:49-51` is irrelevant because the guard already ships in the installed file | no executed proof (no suite exists for the product-option spec) |
| product-option L280 | update value ranks | POST /admin/product-options/:id (ranks) | COVERED | `options.sql:439-440` (`catalog_option_validate_ranks(body->'ranks', ...)`) | no executed proof (no suite exists for the product-option spec). Old cite `p20_sql_validate.sql:59-61` void |
| product-option L313 | 404 nonexistent option | POST /admin/product-options/iDontExist | COVERED | `options.sql:424` raises `Product option with id "%" not found` with `ERRCODE 'BC427'`; `91_admin.sql:529` → `option-missing:`; `admin/server.blood:432-433` returns 404 | no executed proof (no suite exists for the product-option spec). Old cite `p20_sql_validate.sql:28` void |
| product-option L333 | delete option | DELETE /admin/product-options/:id | COVERED | `options.sql:489` (`shop.api_option_delete` → `catalog_option_revise(..., removing => true, ...)`), `:430-432` soft-deletes the option and its values, `reject(409)` at `:429` when in use; arm `91_admin.sql:92` (route 983) | no executed proof (no suite exists for the product-option spec) |
| product-option L344 | store list options | GET /store/product-options | PARTIAL | `native/sql/69_support.sql:78` (`shop.option_list`), arm `native/sql/90_request.sql:117` — live route, but `shop.option_rows` (`:60`, object at `:63-65`) emits only `{id, values}` with **no `title`/`is_exclusive`** | Add the two fields to `69_support.sql:63-65`, then no executed proof (no suite authored for the product-option spec). Old cite `p20_sql_reads.sql:136` void |
| product-option L363 | store filter is_exclusive | GET /store/product-options?is_exclusive= | PARTIAL | arm `90_request.sql:117` is live, but `69_support.sql:78-85` applies **no filter at all** | Implement the `is_exclusive` filter in `shop.option_list`, then no executed proof (no suite authored for the product-option spec) |
| product-option L378 | store filter q | GET /store/product-options?q= | PARTIAL | same: no `q` handling in `69_support.sql:78-85` | Implement the `q` filter in `shop.option_list`, then no executed proof (no suite authored for the product-option spec) |
| product-option L392 | store get option | GET /store/product-options/:id | PARTIAL | `69_support.sql:87` (`shop.option_get`), arm `90_request.sql:118`; document from `:63-65` omits `title` | Add `title`/`is_exclusive` to `shop.option_rows`, then no executed proof (no suite authored for the product-option spec) |
| product-option L407 | store 404 nonexistent | GET /store/product-options/not-found | COVERED | `69_support.sql:92,94` (`reject(404)` for empty rid and for no matching row) | no executed proof (no suite exists for the product-option spec) |

## Cluster 11: Product Option Translations (3 declarations)

All three cited unloaded `p20_sql_policy.sql` / `p20_sql_reads.sql` handlers plus the
non-existent `p20_sql_policy_wire.blood`. The live store option path is
`native/sql/69_support.sql:60,78,87`, which has **no locale parameter** (and no `shop.channel_allows`
call, unlike `65_taxonomy.sql:75`) — and
`native/sql/90_request.sql` exposes no `locale` arm for these actions (its only locale arm is
`locale_list` at `:116`) and never copies `x-medusa-locale` into the body JSON. The routes are
reachable, so these are named behavior gaps rather than absent handlers.

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| option-translation L71 | list with locale query param | GET /store/product-options?locale=de-DE | PARTIAL | `69_support.sql:78` (`shop.option_list`), arm `90_request.sql:117` — live route ignores `locale` entirely; the cited `shop.p20_api_store_option_list_locale` is never installed | Add a `locale` arm and thread it into `option_list`, then no executed proof (no suite authored for the option-translation spec) |
| option-translation L87 | detail with x-medusa-locale header | GET /store/product-options/:id (x-medusa-locale: de-DE) | PARTIAL | `69_support.sql:87` (`shop.option_get`), arm `90_request.sql:118` — no header-to-body extraction exists in the request dispatcher; cited handler never installed | Extract `x-medusa-locale` into the body JSON in the dispatcher, then no executed proof (no suite authored for the option-translation spec) |
| option-translation L105 | no locale returns originals | GET /store/product-options/:id | PARTIAL | `69_support.sql:87` returns the untranslated document, satisfying "no locale"; but the `:63-65` document carries no `title`, so the original title is not returned | Add `title` to `shop.option_rows`, then no executed proof (no suite authored for the option-translation spec) |

---

## Summary

| Cluster | Lane per universe.tsv | Declarations | COVERED | PARTIAL | MISSING | Proven | Authored, unregistered | No suite authored |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Admin Collections | p20_catalog | 10 | 9 | 1 | 0 | 0 | 0 | 10 |
| Store Collections | p20_catalog | 6 | 5 | 1 | 0 | 0 | 6 | 0 |
| Admin Product Categories | p06_search | 34 | 34 | 0 | 0 | 32 | 2 | 0 |
| Store Product Categories | p06_search | 11 | 10 | 1 | 0 | 0 | 11 | 0 |
| Admin Product Tags | p20_catalog | 3 | 2 | 1 | 0 | 0 | 0 | 3 |
| Store Product Tags | p20_catalog | 9 | 8 | 1 | 0 | 0 | 9 | 0 |
| Admin Product Types | p20_catalog | 4 | 3 | 1 | 0 | 0 | 0 | 4 |
| Store Product Types | p20_catalog | 8 | 7 | 1 | 0 | 0 | 8 | 0 |
| Store Product Variants | p20_catalog | 8 | 8 | 0 | 0 | 0 | 8 | 0 |
| Product Options | not listed | 18 | 14 | 4 | 0 | 0 | 0 | 18 |
| Product Option Translations | not listed | 3 | 0 | 3 | 0 | 0 | 0 | 3 |
| **Total** | | **114** | **100** | **14** | **0** | **32** | **44** | **38** |

"Registered suite exists but this line is outside its ranges" is **0** for this lane.

Three axes, deliberately not merged:

- **Implementation**: 100 COVERED / 14 PARTIAL / 0 MISSING. Every one of the 114 declarations has a
  loaded handler and a reachable dispatch arm; the 14 gaps are named behaviors, not absent routes.
- **Citation integrity**: 35/35 definition lines exact, 0 cross-function citations after the containment
  pass (audit note 3b).
- **Verification**: 32 rows have executed paired proof. **82 rows are live-handler-but-no-executed-
  proof** — the backlog, and it is two different jobs: **44 registration, 38 authoring**. In-lane
  (`p20_catalog`) executed proof is 0; all 32 proven rows sit in lane `p06_search`.

## Blockers to Full Parity

**Code (14 rows, blocks COVERED regardless of suites):**

1. **`external_id` guard, admin** — delete `options ?& ARRAY['external_id','external_id[]']` from
   `native/admin/catalog/taxonomy.sql:348`. Affects collections L175, product-tag L71,
   product-type L70 (3 rows). Native currently 400s what upstream filters.
2. **`external_id` guard, store** — delete `body ?& ARRAY['external_id','external_id[]']` from
   `native/sql/65_taxonomy.sql:157`. Affects collections L90, categories L145, tags L86,
   types L86 (4 rows).
3. **Store option document shape** — add `title` and `is_exclusive` to `shop.option_rows`
   (`native/sql/69_support.sql:63-65`; the published-product join at `:73` is a separate constraint).
   Affects L344, L392, and option-translation L105 (3 rows).
4. **Store option filters** — implement `q` and `is_exclusive` in `shop.option_list`
   (`69_support.sql:78`). Affects L363, L378 (2 rows).
5. **Locale plumbing** — `locale` arm for option actions plus `x-medusa-locale` header extraction in
   the request dispatcher. Affects option-translation L71, L87 (2 rows).

**Executed proof (82 rows, blocks proof only — two different jobs):**

*Category A — registration only, 44 rows.* Each row's line is already pinned by an authored
`upstream/parity/<suite>/ranges.json`; the suite is simply absent from `upstream/confirmed.txt`.

| Suite to register | Rows | Clusters |
|---|---:|---|
| `search-store-categories` | 11 | C4 store product categories |
| `catalog-store-tag` | 9 | C6 |
| `catalog-store-type` | 8 | C8 |
| `catalog-store-variant` | 8 | C9 |
| `catalog-store-collection` | 6 | C2 |
| `search-admin-ordering` | 2 | C3 L766, L779 |

Registration stays parent-owned and gated on both servers passing (`upstream/check.mjs:76`, `:146`
treat a listing as proof of a passing paired run). **No new test bodies are needed for these 44.**

*Category B — authoring, 38 rows.* No suite exists for these specs anywhere in `upstream/parity/`:
`collection/admin` 10, `product-tag/admin` 3, `product-type/admin` 4, `product-option` 18,
`option-translation` 3. Bodies currently live in `upstream/cases.mjs` and
`upstream/catalog/collection-writes.mjs` as source-verified declarations only; they must be moved into
a suite looping `directories()` before any listing is honest. `product-option` and `option-translation`
additionally have no `upstream/universe.tsv` row, so they need a lane entry as well as a suite.
Of these 38, **10 are also blocked by code fixes 1-5** and cannot pass as written
(1 in C1, 1 in C5, 1 in C7, 4 in C10, 3 in C11).

*Category C — registered suite, line outside ranges: 0 rows* in this lane.

**Do not register the four store suites blindly.** 4 of the 44 category-A rows are PARTIAL for the
same `external_id` reason (`collection/store L90`, `product-category/store L145`,
`product-tag/store L86`, `product-type/store L86`), and they are pinned by
`catalog-store-collection`, `search-store-categories`, `catalog-store-tag` and `catalog-store-type`.
If those suites run as-is, native answers **400** where upstream returns a filtered list, so either the
pinned body fails (correct — the divergence is real) or it passes vacuously because the spec's
assertion is loose enough to accept an error. Code fix 2 should land first, or those four pins should
be inspected before listing. This is the strictness trap in the opposite direction from the old
ledger's: here a *green* registered run could still be a parity failure.

**Housekeeping:**

6. `native/admin/p20_catalog/` is never installed. Either move its live logic into
    `native/admin/catalog/` or delete the directory; `PATCHES.md` Patch 3 additionally targets
    `native/admin/p20_catalog/study.blood`, which does not exist.
7. Old Blockers 1 and 4 are stale (see audit note 4) and their patches should be withdrawn.
