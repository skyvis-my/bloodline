# P06 Search Engine - Checks Index

## Write Checks

- `p06_write_checks()` — Admin search index write operations (reindex, delete, sync) and store search POST endpoint validation. Covers Medusa 2.25.6 contracts from search.spec.ts clusters B, index/index.spec.ts clusters H, and store-search.spec.ts cluster C. Includes denial cases (anonymous, cross-tenant) and command replay verification.

File: `native/admin/p06_search/p06_write_checks.blood`

### Upstream declarations exercised

| Cluster | Spec | Declarations | Covered by |
| --- | --- | --- | --- |
| B (Reindex) | search.spec.ts:371-431 | B3, B4, B5, B6, B2 (5) | p06_reindex_product, p06_reindex_bad_since, p06_reindex_unknown_field, p06_reindex_unknown_index, p06_reindex_anonymous |
| B (Delete) | search.spec.ts:435-510 | B7, B8, B10 (3) | p06_delete_unknown_index, p06_delete_anonymous, p06_delete_and_verify_shape |
| H (Sync) | index/index.spec.ts:88-127 | H2, H3, H4, H5 + auth (5) | p06_sync_default, p06_sync_full, p06_sync_reset, p06_sync_invalid_strategy, p06_sync_anonymous |
| C (Store search POST) | store-search.spec.ts:144-413 | C1, C2, C3, C4, C9, C10, C12, C13, C14, C15, C16 (11) | p06_store_search_batch through p06_store_search_provider_options_rejected, p06_store_search_anonymous |
| Cross-tenant denial | N/A | 2 | p06_cross_tenant_reindex, p06_cross_tenant_delete |
| Command replay | N/A | 1 | p06_replay_sync |

Total upstream declarations exercised: **27**

### Not covered (require separate read-check or DB-invariant files)

- B9 (delete drops every version + rows) — requires SQL invariant checks on search_index, search_index_version, search_index_sync tables; covered in p06_sql_writes.sql
- B11 (rebuild after migration) — requires workflow orchestration across delete, plan, execute, reindex, then search
- D1-D3 (ingestion subscriber) — event-driven, observable via admin API; requires worker integration
- E1-E3 (hydration) — engine behavior with field expansion; read-only query semantics
- F1-F6 (graph fallback) — unindexed entity search; read-only GET /admin/search
- G1-G9 (RBAC) — requires RBAC module enabled and role setup; policy-layer checks
- H1, H6, H7 (Index Module details/reset) — deprecated module metadata and truncation invariants
