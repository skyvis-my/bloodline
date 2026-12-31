# P13 Inventory Parity Position

60 upstream declarations (56 HTTP + 4 non-HTTP excluded). The declaration ledger distinguishes native checks from upstream execution.

**Genuinely covered now:** Inventory item CRUD (create/update/get/list/delete with field shapes, search, tenant isolation), location level CRUD (create/list/update/delete with validation for negatives, non-existent targets, reservation-blocked deletion), batch level operations (cross-item and per-item batch create/update/delete with force flag), reservation CRUD (create/update/delete with stock sufficiency checks), reservation list with 11 filter variants (location, item ID, quantity/date comparison, description equals/contains/starts_with/ends_with), and authorization policy on all endpoints. All backed by verified SQL in `native/admin/catalog/inventory.sql`, `levels.sql`, and route policies in `admin/operations.blood`.

## Inventory export

The default CSV route uses `shop.inventory_sheet` through `shop.catalog_export`.
The native HTTP trial checks item and location filters, shared variant rows, barcodes,
and access to the completion notice and artifact. The completion notice links to a tenant-scoped CSV attachment.
The trial compares the download with the stored bytes and rejects shopper, foreign
tenant and post-deletion requests. It also checks the exact missing-item response.
The two-location HTTP fixture compares 11 columns for both Shirt and Pants, including
blank cells at the location without Pants and zero reserved quantities at stocked
locations. It rejects incoming-quantity columns. The separate variant fixture checks
that both barcodes appear on their respective rows. These native scenarios have
not been counted as executions of the original upstream test suite.
