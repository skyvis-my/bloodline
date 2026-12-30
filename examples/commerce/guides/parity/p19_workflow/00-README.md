# P19 Workflow Lane — Parity Position

55 declarations across 12 Medusa 2.25.6 spec files. Honest status after filesystem verification:

- **COVERED: 27** — Workflow list/detail/step-success/step-failure/subscribe, cancel 404, super-admin run, upload get/delete/MIME-reject, store list/search/update/currency-validation, locales (2), region full CRUD (10), store-region with payment_providers. Each cites a working route in `native/admin/ops/wfread.blood`, `wfwrite.blood`, `native/admin/shipping/uploads.blood`, `native/admin/pricing/stores.blood`, or `native/sql/63_regions.sql` / `69_support.sql`.
- **PARTIAL: 6** — Cancel and retry return execution documents without the Medusa `{acknowledgement:{hasFailed,hasFinished}}` wrapper; RBAC uses a binary admin flag instead of scoped `workflow_execution:read/update` policies; upload accepts JSON not multipart; presigned URL response omits `extension`, `mime_type`, `size`.
- **MISSING: 22** — Workflow q/status filters (SQL exists in `p19_sql_reads.sql` and `p19_sql_policy.sql` but not wired into dispatch), wildcard RBAC expansion, all 11 cloud announcement/preference routes, all 3 cloud auth user routes, all 4 cloud RBAC routes, 1 internal workflow test.

**Compilation blockers** (must fix before `study.blood` runs):
1. `p19_smoke()` is defined in both `smoke.blood:4` and `p19_sql_policy_wire.blood:201` — rename the latter to `p19_sql_policy_wire_tests()`.
2. `study.blood:7` calls `p19_sql_policy_wire()` but no function by that name exists — update call site after rename.
3. `p19_read_checks()`, `p19_write_checks()`, `p19_deny_checks()` are `priv` — change to `pub` or call from within their own file's entry point.

**Duplicate SQL**: `p19_sql_reads.sql` and `p19_sql_policy.sql` both implement workflow list filtering and cancel/retry acknowledgement under different function names. `p19_sql_writes.sql` and `p19_sql_policy.sql` both create preference tables (`public.p19_cloud_preferences` vs `shop.p19_anouncement_preferences`). The serial integrator should pick one set and drop the other.

Distance to full parity: the 27 COVERED declarations are stable. The 6 PARTIAL need transport-layer changes (multipart, acknowledgement wrappers in dispatch). The 22 MISSING require new route registrations (PATCHES.md Patches 3-5) and a per-resource RBAC module that does not yet exist in native.
