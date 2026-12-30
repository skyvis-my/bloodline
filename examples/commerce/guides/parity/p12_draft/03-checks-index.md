# p12 Draft Orders - Checks Index

## Read-path HTTP checks

| File | Function | Coverage |
|---|---|---|
| `native/admin/p12_draft/p12_read_checks.blood` | `p12_read_checks()` | Clusters A (CRUD reads, denials, filtering), B (edit lifecycle), D (conversion), F (shipping methods), G (calculated shipping) |

## Denial HTTP checks

| File | Function | Coverage |
|---|---|---|
| `native/admin/p12_draft/p12_deny_checks.blood` | `p12_deny_checks()` | Negative matrix: anonymous access (401), shopper access (403), wrong tenant (403/404), invalid payloads (400), oversized bodies (413), missing idempotency keys (400/401), stale revisions (412), edit state conflicts (409), pagination validation (400) |

## Entry point wiring

The study function in `native/admin/p12_draft/study.blood` calls `p12_smoke()` and `p12_sql_policy()`. To include read and denial checks, the integrator should add `p12_read_checks()` and `p12_deny_checks()` to `p12_study()` in `study.blood`.

## Upstream declarations exercised

From `guides/parity/p12_draft/01-upstream-contracts.md`:

| Declaration # | Spec line | Description | Status |
|---|---|---|---|
| 1 | draft-order.spec.ts:181 | GET /admin/draft-orders list | COVERED |
| 2 | draft-order.spec.ts:198 | POST /admin/draft-orders create with email | COVERED |
| 3 | draft-order.spec.ts:213 | POST /admin/draft-orders create without email/customer_id | COVERED |
| 4 | draft-order.spec.ts:231 | GET /admin/draft-orders/:id | COVERED |
| 5 | draft-order.spec.ts:244 | POST /admin/draft-orders/:id update | COVERED |
| 6 | draft-order.spec.ts:256 | Secret key created_by | MISSING (no secret API key auth) |
| 7 | draft-order.spec.ts:301 | DELETE /admin/draft-orders/:id | COVERED |
| 8 | draft-order.spec.ts:319 | Pending transfer blocks edit | PARTIAL (check exists but not wired) |
| 9 | draft-order.spec.ts:861 | No reservations on edit confirm | COVERED |
| 10 | draft-order.spec.ts:973 | Update item metadata | COVERED |
| 11 | draft-order.spec.ts:2310 | Price list customer group at add | MISSING (no price list integration) |
| 12 | draft-order.spec.ts:2345 | Price list customer group at creation | MISSING (no price list integration) |
| 13 | draft-order.spec.ts:2448 | Out-of-stock without allow_backorder | PARTIAL (check deferred to conversion) |
| 14 | draft-order.spec.ts:2465 | Out-of-stock with allow_backorder | PARTIAL (field accepted, check deferred) |
| 15 | draft-order.spec.ts:2489 | Convert with backorder | COVERED |
| 16 | draft-order.spec.ts:461 | Basic conversion | COVERED |
| 17 | draft-order.spec.ts:472 | Tax recomputation on address change | PARTIAL (flat rate used, not jurisdiction-based) |
| 18 | draft-order.spec.ts:562 | Reservations on conversion | COVERED |
| 19 | draft-order.spec.ts:639 | Custom item conversion | COVERED |
| 20 | draft-order.spec.ts:676 | Mixed items conversion | COVERED |
| 21 | draft-order.spec.ts:1133 | Recompute adjustments after promotions | MISSING (no per-item adjustments) |
| 22 | draft-order.spec.ts:1270 | Shipping method adjustments | MISSING (no shipping adjustments) |
| 23 | draft-order.spec.ts:1385 | Automatic item promotion | MISSING (no automatic promotions) |
| 24 | draft-order.spec.ts:1487 | Automatic shipping promotion | MISSING (no automatic promotions) |
| 25 | draft-order.spec.ts:1580 | Keep linked promo on cancel | PARTIAL (promo_codes replaced, not preserved) |
| 26 | draft-order.spec.ts:1608 | Deleted promotion returns empty | PARTIAL (returns 404 instead of empty) |
| 27 | draft-order.spec.ts:1721 | Target rules (product tag) | MISSING (no rule evaluation) |
| 28 | draft-order.spec.ts:1921 | Delete shipping method | COVERED |
| 29 | draft-order.spec.ts:1956 | Delete shipping updates tax | PARTIAL (flat tax rate) |
| 30 | draft-order.spec.ts:2102 | Custom amount shipping | COVERED |
| 31 | draft-order.spec.ts:2141 | Shipping metadata/description | COVERED |
| 32 | calc-shipping.spec.ts:247 | Calculated shipping basic | COVERED (flat rate substitute) |
| 33 | calc-shipping.spec.ts:267 | Custom amount calculated | COVERED |
| 34 | calc-shipping.spec.ts:283 | Flat-rate shipping | COVERED |
| 35 | calc-shipping.spec.ts:298 | Refresh calculated on item add | COVERED |
| 36 | calc-shipping.spec.ts:318 | Reset custom amount | COVERED |
| 37 | calc-shipping.spec.ts:354 | Refresh across confirmed edits | PARTIAL (untested in native suite) |
| 38 | calc-shipping.spec.ts:380 | Refresh pending before confirm | COVERED |
| 39 | calc-shipping.spec.ts:399 | Profile-filtered calculated | MISSING (no profile filtering) |

## Summary

- **Total upstream declarations**: 39
- **COVERED by read checks**: 22 (declarations 1-5, 7, 9-10, 15-16, 18-20, 28, 30-36, 38)
- **PARTIAL coverage**: 8 (declarations 8, 13-14, 17, 25-26, 29, 37)
- **MISSING**: 9 (declarations 6, 11-12, 21-24, 27, 39)

Note: The read checks exercise response shapes, denial cases, and field projections. Some behaviors require SQL-level changes documented in PATCHES.md for full parity.
