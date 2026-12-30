# P15 Customer Lane — Proposed Edits to Shared Files

Ordered, non-contradictory set of edits for the serial integrator. Each entry specifies the target file, anchor location, exact change, and rationale.

---

## 1. Wire invite RBAC policy checks (Gap 4 — PARTIAL, 5 declarations: #58-#62)

**File:** `examples/commerce/native/admin/shipping/16_invites.sql`  
**Anchor:** Line 141, after `shop.invite_seats` call  
**Change type:** Add function call  
**Impact:** Low (single call addition)  
**Status:** Helpers implemented in `p15_sql_policy.sql`; wiring pending

**Addition:**
```sql
-- After line 141 (after: IF body ? 'roles' THEN seats := shop.invite_seats(t, body->'roles'); END IF;)
-- P15 RBAC policy check: validate inviter can grant requested roles
IF body ? 'roles' THEN
    PERFORM shop.p15_validate_invite_roles(t, who, body->'roles');
END IF;
```

**Rationale:** Policy functions `shop.p15_inviter_can_grant` and `shop.p15_validate_invite_roles` are implemented in `native/admin/p15_customer/p15_sql_policy.sql` but not called from `shop.api_post_invites`. This wiring enables RBAC enforcement during invite creation.

---

## 2. Customer export with address expansion (Gap 5 — PARTIAL, 1 declaration: #15)

**File:** `examples/commerce/native/admin/edits/10_customers.sql`  
**Anchor:** Line 281 (`CREATE FUNCTION shop.api_dataexports_customers`)  
**Change type:** Route handler update or function replacement  
**Impact:** Medium (payload size increase for JSON exports with addresses)  
**Status:** Helper implemented in `p15_sql_reads.sql`; not wired to API route

**Option A (recommended):** Update the operation registry to call `shop.p15_dataexports_customers_with_addresses` when the query string contains `fields=*addresses`.

**Option B:** Extend `shop.api_dataexports_customers` to detect `*addresses` in the fields parameter and delegate to the p15 function. See `p15_sql_reads.sql:47-150` for the complete implementation.

**Rationale:** Medusa supports `*addresses` expansion in customer exports. The p15 function implements address expansion for JSON exports but is not wired into the API route.

---

## 3. Email ownership validation against identity entity_id (Gap 3 — MISSING, 6 declarations: #23,#24,#25,#26,#28,#29,#30)

**File:** `examples/commerce/native/sql/60_customers.sql`  
**Anchor:** Line 121 (`CREATE FUNCTION shop.customer_register`)  
**Change type:** Function signature + validation logic  
**Impact:** Medium (requires caller update to pass identity email)  
**Status:** Open

**Proposal:**
```sql
-- Add parameter to shop.customer_register signature:
--   identity_email text DEFAULT NULL

-- At line ~127, after tenant/subject check, add:
IF identity_email IS NOT NULL AND lower(body->>'email') <> lower(identity_email) THEN
    PERFORM shop.reject(401);
END IF;
```

**Caller update:** The Blood route handler for `POST /store/customers` must extract the email from the auth context (identity entity_id or user_metadata.email) and pass it as the `identity_email` parameter.

**Rationale:** Medusa validates that the registration email matches the auth identity's entity_id or user_metadata.email. Native trusts the bearer token subject without email comparison.

---

## 4. Store customer email coexistence (Gap 2 — PARTIAL, 1 declaration: #20)

**File:** `examples/commerce/native/sql/60_customers.sql`  
**Anchor:** Line 121 (`CREATE FUNCTION shop.customer_register`)  
**Change type:** Schema migration required  
**Impact:** High (index change affects all customer operations)  
**Status:** Open

**Proposal:**
```sql
-- Drop existing unique constraint on customer.email
-- Add composite unique index:
CREATE UNIQUE INDEX idx_customer_email_account 
ON public.customer (email, has_account) 
WHERE deleted_at IS NULL;
```

**Rationale:** Medusa allows a `has_account: false` customer and a `has_account: true` customer to share the same email. Native uses `ON CONFLICT DO NOTHING` on the unique email index, which rejects the second registration. This schema change allows coexistence.

---

## 5. Auth identity cascade on customer delete (Gap 1 — PARTIAL, 2 declarations: #13,#14)

**File:** `examples/commerce/native/admin/edits/10_customers.sql`  
**Anchor:** Line 226 (`CREATE FUNCTION shop.api_customerremove_delete_customers_id`)  
**Change type:** Documentation / hook point  
**Impact:** Low (documentation only)  
**Status:** Open (requires host-level integration)

**Proposal:**
```sql
-- After line 263 (after updating customer deleted_at), add comment:
-- NOTE: Auth identity cascade requires host integration. When the customer
-- was the sole actor on an auth identity, the host must delete the identity
-- and its provider identities. See Medusa removeCustomerAccountWorkflow.
-- Native schema has no auth_identity or provider_identity tables.
```

**Rationale:** Medusa deletes the auth identity and provider identities when the customer is the last associated actor. Native has no auth identity model; this requires host-level integration and cannot be implemented purely in SQL.

---

## 6. Invite accept error codes (NEW — PARTIAL, 3 declarations: #47,#49,#50)

**File:** `examples/commerce/native/admin/shipping/16_invites.sql`  
**Anchor:** Line 235 (`IF NOT FOUND THEN PERFORM shop.reject(404); END IF;`)  
**Change type:** Error code differentiation  
**Impact:** Low (error response change)  
**Status:** Overclaim discovered during verification

**Proposal:**
```sql
-- Replace line 235 with differentiated error handling:
IF NOT FOUND THEN
    -- Check if invite exists but is expired
    IF EXISTS (SELECT FROM public.invite i 
               WHERE i.metadata->>'tenant' = t AND i.token = encode(sha256(convert_to(invite_token, 'UTF8')), 'hex')
                 AND i.deleted_at IS NULL AND i.expires_at <= clock_timestamp()) THEN
        PERFORM shop.api_error(401, 'invite_expired', 'Invite token has expired.');
    -- Check if invite exists but is already accepted
    ELSIF EXISTS (SELECT FROM public.invite i 
                  WHERE i.metadata->>'tenant' = t AND i.token = encode(sha256(convert_to(invite_token, 'UTF8')), 'hex')
                    AND i.accepted AND i.deleted_at IS NULL) THEN
        PERFORM shop.api_error(401, 'invite_already_accepted', 'Invite has already been accepted.');
    -- Check if email mismatch (authenticated user)
    ELSIF EXISTS (SELECT FROM public.invite i 
                  WHERE i.metadata->>'tenant' = t AND i.token = encode(sha256(convert_to(invite_token, 'UTF8')), 'hex')
                    AND NOT i.accepted AND i.deleted_at IS NULL AND i.expires_at > clock_timestamp()) THEN
        PERFORM shop.api_error(400, 'invalid_invite', 'Invite email does not match authenticated user.');
    ELSE
        PERFORM shop.reject(404);
    END IF;
END IF;
```

**Rationale:** Checks in `p15_deny_checks.blood` expect 401 for expired/already-accepted invites and 400 for email mismatch, but the SQL returns 404 for all NOT FOUND cases. This causes check failures at runtime.

---

## 7. Duplicate customer group error code (NEW — PARTIAL, 1 declaration: #35)

**File:** `examples/commerce/native/admin/edits/12_groups.sql`  
**Anchor:** Line 277-278 (`EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409);`)  
**Change type:** Error code change  
**Impact:** Low (error response change)  
**Status:** Overclaim discovered during verification

**Proposal:**
```sql
-- Replace line 278 with:
PERFORM shop.api_error(400, 'invalid_data', 'Customer group name already exists.');
```

**Rationale:** Checks in `p15_read_checks.blood:307` and `p15_deny_checks.blood:424` expect 400 with `type="invalid_data"`, but the SQL returns 409. Medusa returns 400 for duplicate group names. This causes check failures at runtime.

---

## Summary

| # | File | Change Type | Declarations | Status |
|---|------|-------------|--------------|--------|
| 1 | `16_invites.sql` | Wire p15 policy functions | #58-#62 (5) | Helpers ready; wiring pending |
| 2 | `10_customers.sql` | Export route update | #15 (1) | Helper ready; wiring pending |
| 3 | `60_customers.sql` | Function signature + logic | #23-#30 (6) | Open |
| 4 | `60_customers.sql` | Schema migration | #20 (1) | Open |
| 5 | `10_customers.sql` | Documentation only | #13-#14 (2) | Open (host integration) |
| 6 | `16_invites.sql` | Error code differentiation | #47,#49,#50 (3) | Overclaim fix |
| 7 | `12_groups.sql` | Error code change | #35 (1) | Overclaim fix |

**Total declarations affected:** 19 (5 COVERED overclaims corrected to PARTIAL, 14 remaining gaps)

**P15 lane deliverables (no changes needed):**
- `p15_sql_policy.sql` — RBAC policy helpers
- `p15_sql_reads.sql` — Export with address expansion
- `p15_sql_validate.sql` — Request validation
- `p15_sql_writes.sql` — Audit documentation
- `p15_*_wire.blood` — Test wiring
- `p15_*_checks.blood` — HTTP checks (read, write, deny)
