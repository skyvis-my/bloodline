# P19 Checks Index

Entry functions in `native/admin/p19_workflow/p19_read_checks.blood`:

- `p19_read_checks()` — Read-path checks for workflow engine executions, uploads, store settings, regions, locales, and cloud surface. Covers 55 upstream declarations from 12 spec files.

## Coverage Summary

| Cluster | Spec Files | Declarations | Covered | Partial | Missing |
|---|---|---|---|---|---|
| Workflow Engine Executions | index.spec.ts, manage.spec.ts, rbac.spec.ts | 12 | 8 | 2 | 2 |
| Uploads | upload.spec.ts, presigned-urls.spec.ts | 5 | 5 | 0 | 0 |
| Store Settings | store.spec.ts | 8 | 4 | 0 | 4 (1 internal) |
| Store Locales | locale.spec.ts | 2 | 2 | 0 | 0 |
| Regions | region/admin/region.spec.ts, region/store/region.spec.ts | 10 | 7 | 0 | 3 (create/update/delete) |
| Cloud Announcements | announcements.spec.ts | 11 | 0 | 1 | 10 |
| Cloud Auth Users | cloud-auth-users.spec.ts | 3 | 0 | 0 | 3 (all POST) |
| Cloud RBAC | rbac.spec.ts | 4 | 0 | 1 | 3 (internal policy) |
| **Total** | **12** | **55** | **26** | **4** | **25** |

### Notes on Coverage

- **COVERED**: Response shape, status code, field names, tenant isolation, and denial cases match upstream contract. Cited native file implements the behavior.
- **PARTIAL**: Native implementation differs from Medusa in mechanism (binary admin flag vs fine-grained RBAC, JSON upload vs multipart form-data, acknowledgement wrapper not wired).
- **MISSING**: Route does not exist in operations.blood, or SQL function exists but is not wired into dispatch table (91_admin.sql). Requires PATCHES.md changes.

### Read-only declarations exercised

The following upstream GET declarations are exercised by `p19_read_checks()`:

1. GET /admin/workflows-executions — list with pagination (COVERED)
2. GET /admin/workflows-executions?q={term} — q text search (MISSING — not wired)
3. GET /admin/workflows-executions?status=nope — invalid status rejection (MISSING — not wired)
4. GET /admin/workflows-executions/:id — detail (COVERED)
5. GET /admin/workflows-executions/:workflow_id/subscribe — SSE (COVERED)
6. GET /admin/uploads/:id — get file (COVERED)
7. GET /admin/uploads — list paginated (COVERED)
8. GET /admin/stores — list stores (COVERED)
9. GET /admin/stores?q={term} — search stores (COVERED)
10. GET /store/locales — locales list (COVERED)
11. GET /admin/regions — list regions (COVERED)
12. GET /admin/regions?q=united&order=-currency_code — search and order (COVERED)
13. GET /admin/regions/:id — get region (COVERED)
14. GET /admin/regions/:id — 404 unknown (COVERED)
15. GET /store/regions/:id?fields=*payment_providers — with providers (COVERED)
16. GET /admin/cloud/announcements — auth required (COVERED via shopper denial)
17. GET /admin/cloud/announcements — return announcements (MISSING — route absent)
18. GET /admin/cloud/announcements — graceful error (MISSING — route absent)
19. GET /admin/cloud/announcements — unreachable (MISSING — route absent)
20. GET /admin/cloud/announcement-preferences — auth required (COVERED via shopper denial)
21. GET /admin/cloud/announcement-preferences — defaults (MISSING — route absent)
22. GET /admin/cloud/announcements — filtered types (MISSING — route absent)
23. GET /admin/cloud/announcements — all disabled (MISSING — route absent)

Denial cases (anonymous, wrong tenant, wrong owner) are included for each accessible endpoint.
