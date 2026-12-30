# p10 Translation - Consolidated Integration Patches

Ordered edits to shared files. Apply sequentially. All p10_ SQL functions are already installed by native/admin/p10_translation/*.sql.

---

## Patch 1: Extend product field registry in locales.sql

**File:** `native/admin/pricing/locales.sql` line 435
**Replace:** `WHEN 'product' THEN ARRAY['title']`
**With:** `WHEN 'product' THEN ARRAY['title','subtitle','description','material']`
**Why:** Medusa 2.25.6 treats products as having 4 translatable fields. Affects declarations 18-22 (statistics expected counts) and 24 (entities listing).

---

## Patch 2: Extend product entity rows in locales.sql

**File:** `native/admin/pricing/locales.sql` line 600
**Replace:** `jsonb_build_object('title',p.title)`
**With:** `jsonb_build_object('title',p.title,'subtitle',p.subtitle,'description',p.description,'material',p.material)`
**Why:** Entities endpoint must return all 4 translatable product fields. Affects declaration 24.

---

## Patch 3: Wire translated_field_count recomputation into settings batch

**File:** `native/admin/pricing/locales.sql` after line 590 (end of update loop in shop.api_localecfg_settings_batch)
**Add:** `PERFORM shop.p10_post_settings_batch_recompute(t, body);`
**Why:** Recomputes translated_field_count column after settings create/update/delete. Affects declarations 46-52 (DB invariant; HTTP statistics already compute on-the-fly).

---

## Patch 4: Use full active fields in statistics computation

**File:** `native/admin/pricing/locales.sql` line 716
**Replace:** `shop.pricing_locales_active_fields(t,kind)`
**With:** `shop.p10_pricing_locales_active_fields_full(t,kind)`
**Why:** Uses extended registry (4 product fields) for statistics expected counts. Affects declarations 18-22. Note: after Patch 1 this may be redundant, but keeps the full registry path explicit.

---

## Patch 5: Use full entity rows in entities listing

**File:** `native/admin/pricing/locales.sql` line 665 (in shop.api_localecfg_entities)
**Replace:** `shop.pricing_locales_entity_rows(t, kind)`
**With:** `shop.p10_pricing_locales_entity_rows_full(t, kind)`
**Why:** Returns all 4 product fields in entities endpoint. Affects declaration 24. Note: after Patch 2 this may be redundant, but keeps the full entity rows path explicit.

---

## Patch 6: Wire enhanced validation into settings batch

**File:** `native/admin/pricing/locales.sql` lines 540-544 (in shop.api_localecfg_settings_batch validation loop)
**Replace line 543-544:**
```sql
IF shop.pricing_locales_registry(kind) IS NULL OR kind = ANY(known)
THEN PERFORM shop.reject(400); END IF;
```
**With:**
```sql
IF shop.p10_translatable_entities(kind) IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = kind || ' is not a translatable entity';
END IF;
IF kind = ANY(known) THEN PERFORM shop.reject(400); END IF;
```

**Replace line 540:**
```sql
IF NOT fields <@ shop.pricing_locales_registry(kind) THEN PERFORM shop.reject(400); END IF;
```
**With:**
```sql
PERFORM shop.p10_validate_fields(kind, fields);
```
**Why:** Returns Medusa-specific error messages naming invalid entity types and field names. Affects declarations 40-42.

**BUG FIX REQUIRED:** p10_sql_validate.sql:p10_reject_with_message calls shop.reject(code, jsonb) but shop.reject accepts only (integer). Fix: change p10_reject_with_message to `RAISE EXCEPTION USING ERRCODE = 'BC' || code::text, MESSAGE = msg;` or inline the RAISE in each validation function.

---

## Patch 7: Wire validation into translation batch (optional)

**File:** `native/admin/pricing/translations.sql` in shop.api_post_translations_batch
**Add:** Validation calls at loop starts (around lines 350, 380, 410)
**Why:** Input validation for translation batch operations. Lower priority; existing structural validation works.

---

## Summary

Patches 1-2 fix the core data model (product fields). Patches 3-5 wire the p10_ functions into shared endpoints. Patch 6 adds Medusa-specific error messages. Patch 7 is optional validation wiring.

After applying: 52 COVERED -> 61 COVERED, 9 PARTIAL -> 0 PARTIAL.
