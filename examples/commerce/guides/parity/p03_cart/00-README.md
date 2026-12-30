# p03 Cart — Parity position

**94 COVERED / 44 PARTIAL / 18 MISSING** of 156 upstream Medusa 2.25.6 declarations.

## Genuinely covered now

Core cart lifecycle: create, retrieve, update, line add/edit/delete, quote, complete, shipping select, taxes, promotions add/clear, customer link. Translations (product, variant, tax line, shipping method names with locale fallback). Tax data persistence. Concurrent completion via advisory locks. Publishable key scoping. Line item ownership enforcement. Completed cart immutability. Delete response envelope. AllowFields for `+region.created_at` and metadata stripping. Concurrent promotion deduplication. 34 denial checks (anonymous, wrong tenant, wrong owner, invalid payloads, oversized bodies, idempotency).

## Remaining distance

**44 PARTIAL** cluster into: (1) 13 promotion allocation strategies need multi-promotion fixtures to verify across/each/percentage/stacked/tax-inclusive; (2) 16 declarations need missing test fixtures (multi-country regions, non-automatic-tax regions, gift card products, digital products, multi-currency promotions, customer-targeted promotions, shared/fractional inventory, multi-profile products); (3) 4 declarations need shipping amount auto-recalculation wired into `shop.line_changed`; (4) 3 declarations need `p03_prune_invalid_shipping_methods` wired into mutation paths; (5) 5 declarations return HTTP errors instead of Medusa workflow envelopes; (6) 3 declarations need general field selection beyond `+region.created_at`.

**18 MISSING**: 5 query.graph declarations (not applicable to native HTTP, totals computed server-side), 6 workflow hook declarations (no hook mechanism), 4 custom_price declarations (no `addToCartWorkflow` equivalent), 2 hook-related declarations, 1 internal workflow step.

**12 PATCHES.md proposals** ready for serial integration: field selection extension (2), validation centralization (6), auto-cleanup wiring (3), optional completed cart listing (1). Applying patches addresses 54 declarations (35%).

## Files in this lane

**Blood checks:** `smoke.blood`, `p03_read_checks.blood`, `p03_write_checks.blood`, `p03_deny_checks.blood`, `p03_sql_policy_wire.blood`, `p03_sql_validate_wire.blood`, `p03_sql_writes_wire.blood`. Entry point: `study.blood` calls `p03_study()` which invokes all check suites.

**SQL helpers:** `p03_sql_reads.sql` (field selection, completed cart access), `p03_sql_writes.sql` (shipping validation, promotion hooks), `p03_sql_validate.sql` (validation helpers), `p03_sql_policy.sql` (authorization policy). All prefixed `p03_` in `shop` schema.

**Ledgers:** `01-upstream-contracts.md` (156 declarations from 7 specs), `02-native-audit.md` (native implementation audit), `03-checks-index.md` (check coverage map), `04-declaration-ledger.md` (per-declaration status with evidence), `PATCHES.md` (12 consolidated integration proposals).
