# p01 RBAC — Lane Parity Position

**Lane**: p01 — RBAC roles, policies, permission caching and field filtering
**Upstream declarations**: 175 (9 spec files, Medusa 2.25.6)
**Date**: 2026-12-30

| Status | Count | Notes |
|--------|-------|-------|
| COVERED | 6 | Admin boolean at `admin/admission.blood:38` and self-access at `admin/access/staffroles.blood:288-298` coincidentally match 6 Medusa contracts (super-admin allowed, no-assignments denied, self-access, unauthenticated denied, first-user admin, super-admin all ops). |
| PARTIAL | 107 | SQL functions exist in `p01_sql_policy.sql`, `p01_sql_reads.sql`, `p01_sql_writes.sql` covering role/policy CRUD, permission resolution with wildcard expansion, assignable introspection, role-user assignment, and scoped assignments. **None are reachable via HTTP**: no `/rbac/*` routes in `admin/operations.blood`, no Blood handler modules, no `.Rbac` policy variant. **Bug**: `p01_sql_validate.sql` references plural table names (`shop.p01_rbac_roles`, `shop.p01_rbac_policies`, `shop.p01_rbac_role_policies`) but the actual tables are singular — 18 references will fail at runtime. |
| MISSING | 62 | Workflows (18), authorize middleware (7), permission caching (9), field filtering (5), invite token redaction (5), export column filtering (3), super admin bootstrap (4), API key role resolution (4), nested resource authorization (2), scope-matching edge cases (5). |

**Genuine distance to full parity**: The SQL foundation covers role/policy CRUD, wildcard permission expansion, and assignable introspection. To reach Medusa parity: (1) fix the table name bug in `p01_sql_validate.sql`, (2) wire 19 route declarations in `admin/operations.blood` and dispatch them in `admin/routes.blood`, (3) create 6 Blood handler modules, (4) add `.Rbac` policy variant, (5) implement authorize middleware, (6) implement permission cache with tag invalidation, (7) implement field-filtering and export column filtering middleware, (8) implement super admin bootstrap hook, (9) implement API key creator role resolution, (10) implement 4 Blood workflows. The 6 COVERED declarations rely on a flat admin boolean, not the role/policy system Medusa uses.
