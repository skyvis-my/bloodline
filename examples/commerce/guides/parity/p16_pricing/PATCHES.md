# P16 Pricing -- Consolidated Patch Proposals

Ordered, non-contradictory set of shared-file edits for the serial integrator.
Each patch identifies the file, anchor, replacement/addition, and reason.

## Patch 1: Default sales channel delete protection

**File:** `native/admin/catalog/channels.sql`
**Anchor:** `shop.api_delete_sales_channels_one` function, after line 208 (`IF NOT FOUND THEN PERFORM shop.reject(404); END IF;`)
**Addition:** Insert before line 211 (the product_sales_channel cleanup):
```sql
    IF shop.p16_is_default_sales_channel(t, rid) THEN
        PERFORM shop.reject(409);
    END IF;
```
**Reason:** Medusa sales-channel.spec.ts line 252 refuses deletion of the default sales channel with an error. Native currently silently clears `default_sales_channel_id` at line 215. The `shop.p16_is_default_sales_channel` helper already exists in `p16_sql_validate.sql` line 618. This changes the behavior from silent-clear to refusal, matching Medusa's guard.

## Patch 2: Wire validation helpers into price list create

**File:** `native/admin/pricing/lists.sql`
**Anchor:** `shop.api_pricelists_create` function (line 430), after initial body type check
**Addition:** Add `PERFORM shop.p16_validate_pricelist_body(body, true);` call to use the centralized validator from `p16_sql_validate.sql`.
**Reason:** Centralizes validation logic. The helper enforces Medusa's exact field whitelist, enum values, date formats and price limits.

## Patch 3: Wire validation helpers into price preference create

**File:** `native/admin/pricing/rates.sql`
**Anchor:** `shop.api_post_price_preferences` function (line 298), at function start
**Addition:** Add `PERFORM shop.p16_validate_price_preference_body(body, true);`
**Reason:** Replaces inline validation with reusable helper that enforces attribute/value required, is_tax_inclusive boolean, no extra fields.

## Patch 4: Wire validation helpers into tax region create

**File:** `native/admin/pricing/zones.sql`
**Anchor:** `shop.api_zones_create` function (line 116), at function start
**Addition:** Add `PERFORM shop.p16_validate_tax_region_body(body, true);` then use `shop.p16_validate_tax_region_exists` for parent_id lookups.
**Reason:** Enforces country-level provider_id requirement and province-level parent_id requirement centrally.

## Patch 5: Wire validation helpers into sales channel create

**File:** `native/admin/catalog/channels.sql`
**Anchor:** `shop.api_channels_create` function (line 155), after line 161's call to `shop.catalog_channel_validate`
**Addition:** Add `PERFORM shop.p16_validate_sales_channel_body(body, true);`
**Reason:** Adds explicit field whitelist checking aligned with Medusa's accepted fields.

## Patch 6: RBAC fine-grained policy types

**File:** `admin/policy.blood`
**Anchor:** The version rule mapping for Extended/Standard/Managed variants
**Addition:** Add new policy types `price:create`, `price:update`, `price:delete` that can be composed with existing `price_list:*` policies.
**Reason:** Medusa rbac.spec.ts separates price_list:* from price:* policies. Native uses a single admin flag. SQL helpers in `p16_sql_policy.sql` provide the building blocks but need Blood-layer policy types to enforce.

## Patch 7: RBAC enforcement on batch price writes

**File:** `admin/operations.blood` or `admin/routes.blood`
**Anchor:** The PricebatchPricesBatch operation definition
**Addition:** Add policy variant that checks for `price:create`, `price:update`, or `price:delete` depending on the batch action before delegating to the SQL function.
**Reason:** Medusa rbac.spec.ts line 115 expects 403 when user has price_list:* but not price:* policies.

## Patch 8: RBAC enforcement on product removal from price lists

**File:** `admin/operations.blood` or `admin/routes.blood`
**Anchor:** The PricebatchProducts operation definition
**Addition:** Add policy check for `price:delete` before allowing product removal.
**Reason:** Medusa rbac.spec.ts line 155 expects 403 without price:delete.

## Patch 9: RBAC enforcement on price list creation with prices

**File:** `admin/operations.blood` or `admin/routes.blood`
**Anchor:** The PricelistsCreate operation definition
**Addition:** Conditional policy: if body contains non-empty prices array (use `shop.p16_price_list_has_prices`), require `price:create`; otherwise only `price_list:create`.
**Reason:** Medusa rbac.spec.ts line 168 expects 403 when creating price list with prices but lacking price:create.

## Patch 10: SQL grants for p16 validation and policy functions

**File:** `native/grants.sql` or equivalent grant staging
**Anchor:** After p16 SQL files are installed
**Addition:** Grant execute on all `shop.p16_*` functions to the application role that runs the SECURITY DEFINER handlers, so the validation helpers can be called from within existing handler functions.
**Reason:** The p16 SQL files REVOKE EXECUTE FROM PUBLIC on each function. The SECURITY DEFINER handlers that call them need explicit grants.

## Not proposed (architectural gaps documented as PARTIAL/MISSING)

- **Error message format:** Medusa returns `{message: "...", type: "..."}` bodies. Native uses `shop.reject(status)` which maps to status codes without custom messages. Changing this requires modifications to `shop.api_error` in `native/sql/00_core.sql` or the dispatcher layer, affecting all lanes.
- **Variant delete physical cascade:** Native hides orphaned prices via JOIN filter (lists.sql:122-127). Physical row deletion on variant delete would require changes to the variant delete handler in `native/admin/catalog/` which is outside this lane.
- **updateTaxRegionsWorkflow empty input:** Medusa internal workflow test. No workflow engine equivalent in native. Documented as MISSING.
