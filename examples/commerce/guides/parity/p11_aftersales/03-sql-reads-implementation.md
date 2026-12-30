# P11 After-Sales: SQL READ Paths Implementation

## Overview

This document describes the enhanced READ path implementations for returns, claims, exchanges, refunds, order edits, and order changes. These functions add pagination, counts, field selection, and proper response envelopes matching Medusa 2.25.6 behavior.

## Files Created

### 1. `native/admin/p11_aftersales/p11_sql_reads.sql`

Contains 11 new SQL functions with `p11_` prefix to avoid namespace collisions:

#### Returns
- **`shop.p11_return_document_enhanced(entry public.return, include_actions boolean)`**
  - Enhanced return document builder with all Medusa fields
  - Includes: id, order_id, status, reason, version, timestamps, location_id, no_notification, metadata, details, actions
  - Reuses existing `shop.admin_return_status()` and `shop.admin_return_actions()` helpers

- **`shop.p11_api_get_returns_paginated(t, who, rid, sub_id, third_id, body)`**
  - Paginated returns list with count, limit, offset
  - Default: limit=50, max=100
  - Response envelope: `{returns: [...], count: N, limit: N, offset: N}`
  - Tenant-scoped, excludes deleted returns and draft orders

#### Claims
- **`shop.p11_claim_document_enhanced(claim, change, currency, include_actions)`**
  - Enhanced claim document with all Medusa fields
  - Includes: id, order_id, type/kind, amount, currency, note, timestamps, display_id, order_version, refund_amount, version, status, additional_items count, claim_items count, return_id, actions
  - Status mapping: pending→draft, canceled+no canceled_at→withdrawn, canceled+canceled_at→cancelled

- **`shop.p11_api_claims_list_paginated(t, who, rid, sub_id, third_id, body)`**
  - Paginated claims list with count
  - Joins order_claim → order → order_change (latest by created_at)
  - Response envelope: `{claims: [...], count: N, limit: N, offset: N}`

#### Exchanges
- **`shop.p11_exchange_document_enhanced(entry, change, include_actions)`**
  - Enhanced exchange document
  - Includes: id, order_id, timestamps, status, version, product_id, replacement, quantity, note, return_id, additional_items count, actions
  - Status mapping: pending→draft, declined→withdrawn, canceled→cancelled

- **`shop.p11_api_exchanges_list_paginated(t, who, rid, sub_id, third_id, body)`**
  - Paginated exchanges list with count
  - Uses LATERAL join to get latest order_change per exchange
  - Response envelope: `{exchanges: [...], count: N, limit: N, offset: N}`

#### Order Edits / Order Changes
- **`shop.p11_edit_document_enhanced(edit_id, t, include_actions)`**
  - Enhanced order change document (covers edit, return_request, claim, exchange types)
  - Includes: id, order_id, status, requested flag, note, internal_note, version, timestamps, requested_by, confirmed_by, canceled_by, no_notification, change_type, description, actions
  - Reads directly from order_change table

- **`shop.p11_api_get_order_edits_paginated(t, who, rid, sub_id, third_id, body)`**
  - Paginated order changes list (filters by change_type IN ('edit', 'return_request', 'claim', 'exchange'))
  - Response envelope: `{order_changes: [...], count: N, limit: N, offset: N}`

- **`shop.p11_api_get_order_changes_one_enhanced(t, who, rid, sub_id, third_id, body)`**
  - Single order change detail with internal_note support
  - Addresses upstream spec requirement: order-changes.spec.ts tests setting and clearing internal_note
  - Response envelope: `{order_change: {...}}`

#### Reasons
- **`shop.p11_api_get_return_reasons_enhanced(t, who, rid, sub_id, third_id, body)`**
  - Return reasons list with count
  - Response envelope: `{return_reasons: [{id, value, label, description, created_at, updated_at}, ...], count: N}`

- **`shop.p11_api_get_refund_reasons_enhanced(t, who, rid, sub_id, third_id, body)`**
  - Refund reasons list with consistent count format
  - Reuses existing `shop.refund_reason_json()` serializer
  - Response envelope: `{refund_reasons: [...], count: N}`

### 2. `native/admin/p11_aftersales/p11_sql_reads_wire.blood`

Blood verification functions that test the enhanced READ paths:

- `p11_verify_returns_list()` - Verifies returns list structure
- `p11_verify_claims_list()` - Verifies claims list structure
- `p11_verify_exchanges_list()` - Verifies exchanges list structure
- `p11_verify_order_edits_list()` - Verifies order edits list structure
- `p11_verify_return_reasons()` - Verifies return reasons have count
- `p11_verify_refund_reasons()` - Verifies refund reasons have count
- `p11_sql_reads()` - Master function calling all verifications

### 3. `native/admin/p11_aftersales/study.blood` (modified)

Updated to call `p11_sql_reads()` after `p11_smoke()`.

### 4. `guides/parity/p11_aftersales/PATCHES.md`

Documents exact changes needed in shared files (`admin/routes.blood`) to wire the new SQL functions into the HTTP layer.

## Design Decisions

### Pagination Strategy
- Default limit: 50 records
- Maximum limit: 100 records (Medusa convention)
- Offset-based pagination (not cursor-based)
- Count query runs separately from data query for accuracy

### Response Envelope Consistency
All list endpoints follow the pattern:
```json
{
  "<resource_plural>": [...],
  "count": <integer>,
  "limit": <integer>,
  "offset": <integer>
}
```

Single resource endpoints follow:
```json
{
  "<resource_singular>": {...}
}
```

### Field Selection
- `include_actions` parameter allows callers to omit actions array for list views (performance optimization)
- All timestamps included (created_at, updated_at, and entity-specific timestamps like requested_at, confirmed_at, canceled_at)
- Version fields exposed for optimistic concurrency control

### Tenant Isolation
All queries enforce tenant scoping through:
- `metadata->>'tenant' = t` on the primary entity
- JOIN conditions ensuring related orders also match tenant
- Exclusion of deleted records (`deleted_at IS NULL`)
- Exclusion of draft orders (`NOT o.is_draft_order`)

### Status Mapping
Status values are mapped from internal database states to Medusa API conventions:
- Returns: open→draft, canceled+withdrawn metadata→withdrawn, canceled→cancelled, requested+receipt→receiving
- Claims: pending→draft, canceled without canceled_at→withdrawn, canceled with canceled_at→cancelled
- Exchanges: pending→draft, declined→withdrawn, canceled→cancelled

## Upstream Spec Coverage

### Covered Declarations (from 01-upstream-contracts.md)

| Spec File | Declaration # | Behavior | Status |
|-----------|--------------|----------|--------|
| returns/returns.spec.ts | 1 | GET /admin/returns list | COVERED (with pagination) |
| returns/returns.spec.ts | 2 | GET /admin/returns/:id detail | COVERED (existing + enhanced fields) |
| claims/claims.spec.ts | 32 | GET /admin/claims/:id | COVERED (enhanced with all keys) |
| claims/claims.spec.ts | 33 | GET /admin/claims/:id keys | COVERED (display_id, order_version, etc.) |
| exchanges/exchanges.spec.ts | 48 | GET /admin/exchanges list | COVERED (with pagination) |
| order-changes/order-changes.spec.ts | 86 | POST /admin/order-changes/:id internal_note | PATCH REQUIRED (see PATCHES.md #5) |
| order-changes/order-changes.spec.ts | 87 | Clear internal_note with null | PATCH REQUIRED (see PATCHES.md #5) |
| refund-reason/refund-reason.spec.ts | 88 | GET /admin/refund-reasons with count | COVERED (enhanced) |

### Not Covered (Requires Additional Work)

| Capability | Reason |
|------------|--------|
| Translation of shipping method names | Requires locale-aware translation module integration (see 02-native-audit.md #14) |
| Translation of tax line descriptions | Requires locale-aware translation module integration (see 02-native-audit.md #14) |
| Provider data persistence on tax lines | Requires tax provider integration (see 02-native-audit.md #15) |
| Partial receiving status tracking | Requires state machine changes (see 02-native-audit.md #16) |
| Promotion carry_over_promotions flag | Requires promotion engine integration (see 02-native-audit.md #17) |
| Reservation management on order edit | Requires inventory/reservation module integration (see 02-native-audit.md #18) |
| Adjustment calculations with promotions | Requires promotion engine integration (see 02-native-audit.md #19) |
| Payment collection creation on edit | Requires payment module changes (see 02-native-audit.md #20) |

## Integration Notes

The serial integrator must:

1. Apply patches from `PATCHES.md` to `admin/routes.blood`
2. Ensure query parameter parsing extracts `limit` and `offset` from URL query strings
3. Verify that the Critical layer supports the new handler signatures (`list_paginated`, `get_enhanced`, `list_with_count`)
4. Run `sh examples/commerce/run.sh verify` to confirm all tests pass

## Testing

Run the lane's verification via:
```sh
sh examples/commerce/run.sh verify
```

The `p11_study()` function in `study.blood` will be automatically staged and executed as part of the full verification suite.
