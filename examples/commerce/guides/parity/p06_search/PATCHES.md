# p06 Search Engine - Consolidated Patches for Serial Integrator

All patches are ordered by dependency. Each patch names the exact file, anchor, and change.
No patch modifies a file inside another lane's directory.

---

## Patch 0 - Resolve duplicate Blood function names

**Problem:** p06_read_checks.blood, p06_write_checks.blood and p06_deny_checks.blood share
9 function names in namespace storefront.verify. Blood compiles strictly; duplicates prevent
all three files from loading.

**Rename in p06_deny_checks.blood** (prepend `p06_deny_` to avoid collision):

| Current name | New name |
|---|---|
| p06_admin_search_anonymous | p06_deny_admin_search_anon |
| p06_store_search_non_opted_entity | p06_deny_store_non_opted |
| p06_store_search_unregistered_entity | p06_deny_store_unregistered |
| p06_store_search_bad_fields | p06_deny_store_bad_fields |
| p06_store_search_bad_order_direction | p06_deny_store_bad_order |

**Rename in p06_write_checks.blood** (prepend `p06_wc_` to avoid collision):

| Current name | New name |
|---|---|
| p06_store_search_batch | p06_wc_store_batch |
| p06_store_search_single | p06_wc_store_single |
| p06_store_search_fields_narrow | p06_wc_store_fields_narrow |
| p06_store_search_provider_options_rejected | p06_wc_store_provider_opts |

Update the entry-point functions (p06_deny_checks, p06_write_checks) to call the renamed
symbols. No signature changes.

---

## Patch 1 - Wire p06 checks into study.blood

**File:** examples/commerce/native/admin/p06_search/study.blood

**Replace** the body of p06_study() with:

```blood
priv fn p06_study() needs { http.Client } fails { Failure } {
    p06_smoke()?
    p06_read_checks()?
    p06_write_checks()?
    p06_deny_checks()?
}
```

This is safe after Patch 0 resolves the duplicate names.

---

## Patch 2 - Add p06 SQL dispatch cases to the admin router

**File:** examples/commerce/native/sql/91_admin.sql

**Anchor:** After line 491 (`WHEN 541 THEN result := shop.api_get_index_details(...)`)

**Add** three new dispatch cases for the p06 read projections. The operation codes must
match whatever the operations.blood constants resolve to (see Patch 3).

```sql
        WHEN 5210 THEN result := shop.p06_api_get_search(t,who,rid,sub_id,third_id,filters);
        WHEN 5400 THEN result := shop.p06_api_get_search_indexes(t,who,rid,sub_id,third_id,filters);
        WHEN 5410 THEN result := shop.p06_api_get_index_details(t,who,rid,sub_id,third_id,filters);
```

NOTE: These are ADDITIVE. The existing 521/540/541 cases remain untouched so the old
flat-shape routes keep working. The integrator decides whether to flip the route constants
to the new codes or run both in parallel behind a feature flag.

---

## Patch 3 - Add p06 admin operation constants and route bindings

**File:** examples/commerce/admin/operations.blood

**Anchor:** Near the existing GetSearch / GetSearchIndexes / GetIndexDetails definitions.

**Add** new operation enum variants and route bindings:

```blood
.GetSearchP06 => get(GET_SEARCH_P06, "/admin/search",
    .Extended(.GetSearch), .Admin, .Query),
.GetSearchIndexesP06 => get(GET_SEARCH_INDEXES_P06, "/admin/search-indexes",
    .Extended(.Indexread), .Admin, .Empty),
.GetIndexDetailsP06 => get(GET_INDEX_DETAILS_P06, "/admin/index/details",
    .Extended(.Indexread), .Admin, .Empty),
```

And for write operations:

```blood
.IndexjobsReindexP06 => post(INDEXJOBS_REINDEX_P06, "/admin/search-indexes/{id}/reindex",
    .Extended(.Indexwrite), .Admin, .Body, .Optional),
.IndexjobsDeleteP06 => delete(INDEXJOBS_DELETE_P06, "/admin/search-indexes/{id}",
    .Extended(.Indexwrite), .Admin, .Empty),
.IndexjobsSyncP06 => post(INDEXJOBS_SYNC_P06, "/admin/index/sync",
    .Extended(.Indexwrite), .Admin, .Body, .Optional),
```

Add corresponding match arms in the handler dispatch section that call the p06_ SQL
functions via the Critical command layer.

---

## Patch 4 - Wire store search p06 SQL into the request dispatcher

**File:** examples/commerce/native/sql/90_request.sql

**Anchor:** Line 36 (`WHEN 'product_search' THEN result := shop.product_search(t,who,body);`)

**Add** a new action case for the p06 store search:

```sql
        WHEN 'product_search_p06' THEN result := shop.p06_api_store_search(t,who,rid,sub_id,third_id,body,NULL);
```

The last parameter (publishable_key_id) is NULL here; the integrator should extract it
from the request context (publishable key header) and pass it through.

---

## Patch 5 - Grant execute on p06 functions to the shop role

**Files:** All four p06_sql_*.sql files already end with GRANT statements. Verify that
the run.sh staging order installs them AFTER 91_admin.sql so the shop role exists.

**File:** examples/commerce/run.sh (if needed)

**Anchor:** The SQL staging section.

**Verify** the glob `native/admin/p06_search/*.sql` is included. If not, add it after the
existing lane SQL globs.

---

## Patch 6 - Replace blanket admin check with RBAC policy in admin search

**File:** examples/commerce/native/admin/ops/70_search.sql (or the p06 replacement)

**Anchor:** The auth check at the top of the function.

**Change:** Replace the implicit admin-only check with a call to
`shop.p06_readable_search_entities(t, who, requested_entities)`. This implements
Medusa's filterReadableEntities: silent entity drop based on roles, returning 200 with
empty results for no-role actors instead of 403.

This patch is only needed when the integrator enables the p06 admin search route
(Patch 2/3). The existing 70_search.sql keeps its current behavior.

---

## Patch 7 - Add publishable key scoping to store search

**File:** examples/commerce/native/sql/10_catalog.sql (or the p06 replacement)

**Anchor:** The product_search function (line 407).

**Change:** When the p06 store search is active, add a filter that resolves the
publishable key to sales channel IDs via `shop.p06_publishable_key_channels(pk_id)`
and restricts results to products available in those channels. Also add
`status = 'published'` filter (Medusa C5).

This patch is only needed when the integrator enables the p06 store search route
(Patch 4). The existing product_search keeps its current behavior.

---

## Summary of patch dependencies

1. Patch 0 (rename duplicates) - no dependencies, do first
2. Patch 1 (wire checks into study.blood) - depends on Patch 0
3. Patch 2 (admin SQL dispatch) - no dependencies
4. Patch 3 (admin operation constants) - depends on Patch 2 (codes must match)
5. Patch 4 (store search dispatch) - no dependencies
6. Patch 5 (verify SQL grants) - depends on Patches 2, 4
7. Patch 6 (RBAC policy) - depends on Patch 2
8. Patch 7 (publishable key scoping) - depends on Patch 4
