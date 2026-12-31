# Inventory integration

The native server formats missing inventory items in `admin/server.blood`.
The SQL lookup raises 404 and the HTTP layer supplies the resource name and ID.
The assertion lives in `native/admin/catalog/inventory.blood`.

Default CSV requests use `shop.inventory_sheet`. The notification URL names
the generated file under `/admin/uploads/`. Retrieval checks both the tenant
artifact and the completed inventory workflow before returning CSV bytes.
The original artifact ID continues to return the JSON envelope.

See [the declaration ledger](04-declaration-ledger.md) for remaining checks.
