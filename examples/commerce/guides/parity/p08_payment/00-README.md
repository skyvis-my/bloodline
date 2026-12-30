# P08 Payments -- Parity Position

**28 / 68 COVERED, 7 PARTIAL, 33 MISSING.**

Genuinely covered today (native routes + existing SQL, no patches required):
- Capture full and idempotent re-capture via mark-as-paid (decl 1, 3).
- Refund basic, zero/negative/over-amount rejection, multiple refunds, canceled-order block (decl 4, 12-14, 18, 20).
- Critical transport-level replay for refunds (decl 6, 7).
- Idempotent cart completion retry (decl 28).
- Authorize pending session and cross-order rejection (decl 29, 31).
- Store and admin session creation with 404 on missing collection (decl 39-43).
- Mark-as-paid with default provider and acting-admin recording (decl 46, 48).
- Session replacement rejects authorized, captured, pending_authorization (decl 54, 55, 57).
- Session update: client_data nesting, merge/clear, provider-data isolation, cross-collection rejection, extra-field rejection (decl 63-65, 67, 68).

Top blockers to full parity (33 MISSING):
1. **Unwired SQL** (15 decl): p08_ SQL functions exist but are not connected to routes. Requires 90_request.sql CASE additions and admin_bridge.blood action renames.
2. **Webhook endpoint** (6 decl): No `/hooks/payment/{provider}` route exists.
3. **Workflow engine** (5 decl): No capturePaymentWorkflow / refundPaymentWorkflow infrastructure.
4. **Schema gaps** (5 decl): `refund.idempotency_key` column, `payment_account_holder` table, `region_payment_provider` junction table may not exist in Medusa schema.
5. **Half-written refund** (2 decl): Two-phase refund with idempotency journal not implemented.
6. **Credit lines and epsilon** (4 decl): Credit line creation and currency epsilon tolerance not wired into live refund path.

Additional lane defects found during verification:
- study.blood only calls p08_smoke(); read/write/deny checks are NOT wired in.
- p08_sql_policy.sql and p08_sql_writes.sql define 3 duplicate SQL functions (will fail on install).
- PATCHES.md references 9 function names that do not exist in any SQL file.
