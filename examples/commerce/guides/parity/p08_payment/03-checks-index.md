# P08 Payment - Checks Index

## Write Checks

- `p08_write_checks()` in `native/admin/p08_payment/p08_write_checks.blood`
  - Cluster 1: Admin Payment Capture (declarations 1-3)
  - Cluster 2: Admin Payment Refund (declarations 4, 12-14, 18, 20, 6)
  - Cluster 3: Pending Authorization / Cart Complete (declarations 27-28)
  - Cluster 4: Admin Order Payment Session Authorize (declarations 29, 31)
  - Cluster 5: Payment Session Creation (declarations 39, 41-43)
  - Cluster 6: Mark-as-Paid (declarations 46, 48)
  - Cluster 7: Region Validation (declarations 51-53 documented as MISSING)
  - Cluster 8: Replace Payment Session (declarations 54, 61)
  - Cluster 9: Update Payment Session Client Data (declarations 63, 67-68)
  - Cluster 10: Anonymous and Cross-Tenant Denial

## Read Checks

- `p08_read_checks()` in `native/admin/p08_payment/p08_read_checks.blood`
  - Cluster A: Admin payments list (anonymous denial, cross-tenant, structure)
  - Cluster B: Admin refunds list (anonymous denial, cross-tenant, structure)
  - Cluster C: Payment providers list (anonymous denial, structure)
  - Cluster D: Refund response shape verification
  - Cluster E: Payment session captures shape

## Deny Checks

- `p08_deny_checks()` in `native/admin/p08_payment/p08_deny_checks.blood`
  - 1. Anonymous denial (7 checks: capture, refund, paycol list, mark-as-paid, authorize, payments list, providers list)
  - 2. Wrong tenant denial (6 checks: paycol get/delete, mark-as-paid, sessions, payments list, refunds list)
  - 3. Invalid payload denial (13 checks: capture bad amounts, refund bad bodies, mark-as-paid missing order, authorize missing/cross-order)
  - 4. Store session creation denials (2 checks: missing provider, nonexistent collection)
  - 5. Store session update denials (2 checks: extra fields, cross-collection)
  - 6. Webhook unknown provider (1 check)
  - 7. Admin paycol CRUD denials (4 checks: invalid body, missing order, nonexistent get/delete)

## Smoke Check

- `p08_smoke()` in `native/admin/p08_payment/smoke.blood`
  - Verifies SQL policy functions exist (comments only, no assertions)
  - Basic payment list query (GET /admin/payments?limit=1)

## Study Entry

- `p08_study()` in `native/admin/p08_payment/study.blood`
  - **Current**: calls only `p08_smoke()`
  - **Required**: calls `p08_smoke()`, `p08_read_checks()`, `p08_write_checks()`, `p08_deny_checks()`
  - Fix documented in PATCHES.md entry H
