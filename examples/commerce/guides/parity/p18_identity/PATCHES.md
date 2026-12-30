# p18 Identity -- Consolidated Patches for Serial Integrator

Ordered, non-contradictory set of shared-file edits. Apply in sequence.
Each patch specifies: file, anchor, replacement, reason.

---

## Patch A: Fix p18 auth cascade SQL before wiring

**File:** `native/admin/p18_identity/p18_sql_writes.sql`
**Anchor:** `shop.p18_user_delete_with_auth_cascade` (line 30)
**Change:** Rewrite to use actual schema. `public.auth_identity` has no `user_id` or `customer_id` columns; `public.auth_provider_identity` does not exist. The auth identity <-> user link is via `auth_identity.app_metadata` or a separate mapping. Until the correct join is identified, this function is dead code.
**Reason:** Function references non-existent tables/columns and would fail at runtime.

---

## Patch B: Fix p18 role assignment SQL before wiring

**File:** `native/admin/p18_identity/p18_sql_writes.sql`
**Anchor:** `shop.p18_role_assignment_with_policy_check` (line 152)
**Change:** (1) Replace `public.role` and `public.user_role` references with `public.user_rbac_role` (the actual table). (2) Fix `shop.staffroles_batch(t, who, target_id, assignments)` call -- the actual signature is `shop.staffroles_batch(body jsonb)` (1 arg, not 4).
**Reason:** Function references non-existent tables and calls existing function with wrong arity.

---

## Patch C: Fix p18 policy SQL RBAC joins

**File:** `native/admin/p18_identity/p18_sql_policy.sql`
**Anchor:** `shop.p18_audit_read_permitted`, `shop.p18_event_read_permitted`, `shop.p18_event_payload_permitted`
**Change:** Remove JOIN with `public.rbac_role` (table does not exist). Query `public.user_rbac_role.rbac_role_id` directly against known role name patterns, or drop these functions and rely on the existing Admin guard.
**Reason:** Functions reference non-existent `public.rbac_role` table.

---

## Patch D: Self-deletion prevention in user delete

**File:** `native/admin/shipping/14_users.sql`
**Anchor:** `shop.api_delete_users_one` (line 171), after the `SELECT * INTO u FROM public.user ... FOR UPDATE`
**Change:** Add `IF who = rid THEN PERFORM shop.reject(400); END IF;` (compare actor short ID with target short ID).
**Reason:** Medusa spec #9 returns 400 on self-deletion. Existing implementation has no such check.

---

## Patch E: Secret key type support in key creation

**File:** `native/admin/shipping/13_keys.sql`
**Anchor:** `shop.api_keyadmin_create` (line 78), body validation
**Change:** Replace `body->'type' IS DISTINCT FROM '"publishable"'::jsonb` with `body->>'type' NOT IN ('secret', 'publishable')`.
**Reason:** Medusa spec #39 supports both secret and publishable key types.

---

## Patch F: Return token on key creation

**File:** `native/admin/shipping/13_keys.sql`
**Anchor:** `shop.api_keyadmin_create` (line 78), response construction after INSERT
**Change:** Include the raw token in the response: `shop.keyadmin_document(t, k) || jsonb_build_object('token', raw_token)`.
**Reason:** Medusa specs #39, #51 return the raw token only on creation.

---

## Patch G: Free-text search on API keys

**File:** `native/admin/shipping/13_keys.sql`
**Anchor:** `shop.api_keyadmin_list` (line 63), body validation
**Change:** Accept optional `q` parameter. When present, add `AND strpos(lower(k.title), lower(body->>'q')) > 0` to the WHERE clause. Remove the rejection of non-empty bodies.
**Reason:** Medusa specs #40, #50 require title search. Alternative: wire `shop.p18_api_keyadmin_list` from p18_sql_reads.sql as a separate route.

---

## Patch H: Audit log sort validation

**File:** `native/admin/ops/60_audit.sql`
**Anchor:** `shop.api_get_audit_logs` (line 206), body parsing
**Change:** Add `IF body->>'order' IS NOT NULL AND body->>'order' NOT IN ('started_at', '-started_at', '') THEN PERFORM shop.reject(400); END IF;`
**Reason:** Medusa spec #349 rejects invalid sort fields.

---

## Patch I: Sensitive event suppression

**File:** `native/admin/ops/30_eventread.sql`
**Anchor:** Delivered event listing query
**Change:** Add `AND NOT shop.p18_event_is_sensitive(event_name)` to the WHERE clause for delivered events. The function `shop.p18_event_is_sensitive` is defined in p18_sql_policy.sql and is valid (pure logic, no table references).
**Reason:** Medusa spec #329 excludes auth.password_reset and auth.verification_requested from delivered events.

---

## Patch J: Wire key search route (if using separate function)

**File:** `admin/routes.blood` and `admin/operations.blood`
**Anchor:** Keyadmin handler group
**Change:** If Patch G is not applied, add a new route mapping GET `/admin/api-keys` with query parameters to `shop.p18_api_keyadmin_list`.
**Reason:** The p18 search function exists but has no HTTP entry point.

---

## Summary

| Patch | File | Type | Depends on |
|-------|------|------|------------|
| A | p18_sql_writes.sql | Fix broken SQL | -- |
| B | p18_sql_writes.sql | Fix broken SQL | -- |
| C | p18_sql_policy.sql | Fix broken SQL | -- |
| D | 14_users.sql | Add behavior | -- |
| E | 13_keys.sql | Add behavior | -- |
| F | 13_keys.sql | Add behavior | E |
| G | 13_keys.sql | Add behavior | -- |
| H | 60_audit.sql | Add behavior | -- |
| I | 30_eventread.sql | Add behavior | -- |
| J | routes.blood + operations.blood | Wire route | G (if not applied) |

Patches A-C must be applied before the corresponding p18 SQL functions can be wired into routes.
Patches D-I are independent shared-file edits that add missing behaviors directly.
Patch J is an alternative to Patch G.
