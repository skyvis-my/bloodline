# p12 Draft Orders, Calculated Shipping and Conversion

**Parity position**: 22 of 39 upstream declarations COVERED, 8 PARTIAL, 9 MISSING.

**Genuinely covered now** (backed by existing SQL + Blood tests):
- Draft CRUD: list, create (with/without email), get, update, delete
- Edit lifecycle: begin/confirm/cancel, no-reservations-on-confirm, metadata merge
- Conversion: basic, custom items, mixed variant+custom, backorder, reservations
- Shipping methods: add with metadata/description, delete, custom amount flag
- Calculated shipping: provider-calculated price, custom override, flat-rate, refresh on item add, reset custom to null, pending preview refresh

**Partial coverage** (helper logic exists in p12_ SQL but is not wired into route handlers):
- Pending transfer blocking edit (p12_check_no_pending_transfer exists, api_draft_begin does not call it)
- Stock check deferred to conversion instead of item-add time (p12_check_stock_available exists, draft_item_action does not call it)
- Flat 5% tax on conversion instead of jurisdiction-based rate (20_drafts.sql:712)
- Promo preservation on cancel (snapshot restore works, re-add may duplicate)
- Deleted promotion returns 404 instead of empty list (p12_filter_valid_promo_codes exists, unwired)
- Multi-shipping-method tax distribution (same flat-rate root cause)
- Cross-edit calculated shipping refresh (mechanism works but untested)

**Missing** (no implementation or helper exists):
- Secret key authentication for created_by (no secret API key auth in native)
- Price list integration for customer groups (draft_line filters price_list_id IS NULL)
- Per-item discount adjustments in preview (promo codes stored, not computed)
- Shipping method adjustments in preview
- Automatic promotion discovery and application
- Promotion target rules evaluation (product tag filtering)

**Remaining distance**: 17 declarations need work. 8 PARTIAL require wiring existing p12_ helpers into 20_drafts.sql and 21_draft_actions.sql (documented in PATCHES.md, 11 integration points). 9 MISSING require either infrastructure changes (promotion engine, price list lookup, secret key auth) or new SQL functions. The PATCHES.md consolidates all shared-file edits into one ordered set (A through K) for the serial integrator.
