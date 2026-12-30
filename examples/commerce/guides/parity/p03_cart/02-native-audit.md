# p03 native audit - store cart lifecycle, completed carts, cart totals

The native implementation routes every storefront cart operation through the
`shop.request` dispatcher in `native/sql/90_request.sql`. Each action maps to
a `shop.*` SQL function in the `shop` schema. HTTP handlers live in
`native/storage.blood` (operation -> action), with the typed contract declared
in `admin/operations.blood` and `admin/routes.blood`.

## Cart operations wired through shop.request

| Action | SQL function | Source |
|---|---|---|
| `cart_create` | `shop.cart_create` | `native/sql/20_cart.sql:221` |
| `cart_get` | `shop.cart_get` | `native/sql/20_cart.sql:46` |
| `add_line` | `shop.add_line` | `native/sql/21_lines.sql:52` |
| `edit_line` | `shop.edit_line` | `native/sql/21_lines.sql:148` |
| `delete_line` | `shop.delete_line` | `native/sql/21_lines.sql:200` |
| `quote` | `shop.quote` | `native/sql/22_quote.sql:1` |
| `checkout` | `shop.checkout` | `native/sql/30_checkout.sql:1` |
| `contact` | `shop.contact` | `native/sql/66_contacts.sql:99` |
| `link_customer` | `shop.link_customer` | `native/sql/66_contacts.sql:246` |
| `delivery_select` | `shop.delivery_select` | `native/sql/67_delivery.sql:293` |
| `delivery_taxes` | `shop.delivery_taxes` | `native/sql/67_delivery.sql:372` |
| `delivery_add` | `shop.delivery_add` | `native/sql/67_delivery.sql:421` |
| `delivery_clear` | `shop.delivery_clear` | `native/sql/67_delivery.sql:445` |
| `options_list` | `shop.options_list` | `native/sql/67_delivery.sql:464` |
| `calculate` | `shop.calculate` | `native/sql/67_delivery.sql:500` |
| `collection` | `shop.collection` | `native/sql/23_sessions.sql` |
| `session` | `shop.session` | `native/sql/23_sessions.sql` |

## Supporting SQL helpers (shop schema, cart-related)

`shop.cart_access`, `shop.owned`, `shop.owned_read`, `shop.checkout_totals`,
`shop.cart_metadata`, `shop.cart_address_document`, `shop.cart_current_collection`,
`shop.cart_translation`, `shop.cart_line_display`, `shop.cart_shipping_documents`,
`shop.cart_promotion_preview`, `shop.cart_promotion_adjustments`,
`shop.cart_change_promotion_codes`, `shop.cart_promotion_rows`,
`shop.validate_cart_campaigns`, `shop.cart_stock`, `shop.allocate_cart_stock`,
`shop.check_line_stock`, `shop.line_changed`, `shop.quote_destination`,
`shop.save_cart_address`, `shop.tax_province`, `shop.cart_pricing_region`,
`shop.delivery_options`, `shop.delivery_option`, `shop.delivery_details`,
`shop.delivery_merchandise`, `shop.delivery_destination`, `shop.delivery_unit_amount`,
`shop.delivery_rule_matches`, `shop.delivery_postal_matches`,
`shop.lock_delivery_policy`, `shop.ground_option`, `shop.check_cart_provider`,
`shop.require_region_provider`, `shop.pricing_lock_promotions`.

No `p03_` SQL functions exist yet. Implementers must prefix new objects with
`p03_` in the `shop` schema.

## Per-capability audit

### Cart creation (POST /store/carts) - COVERED

- Route: `admin/operations.blood:968` (`Operation.Create`, `Standard.Create`,
  `Authenticated`, `BodyQuery`, `Optional`, `replay_seconds: 86_400`).
- Handler: `native/storage.blood:13` maps `CREATE` to `cart_create`.
- SQL: `shop.cart_create` at `native/sql/20_cart.sql:221`.
- Response: `{ cart: {...} }` via `shop.cart_get`.
- Rejects: mismatched currency vs region (`api_error 400 invalid_data`),
  unknown region (404), unknown channel (400), invalid email/locale/metadata
  (400), more than 32 items (400), shipping address country outside region
  (400 via `shop.contact`).
- Native HTTP checks: `native/http/cart.blood:54-77` (`native_pending_cart`),
  `native/http/cart.blood:148-235` (`native_cart`).
- Upstream parity: `upstream/parity/store-carts/ranges.json` covers
  cart.spec.ts lines 264-285, 287-335, 683-703, 705-730, 732-764, 5603-5663,
  6378-6402, 6404-6438, 6440-6465, 6467-6477, 6479-6493, 6495-6512, 6514-6532.

### Cart retrieval (GET /store/carts/:id) - COVERED

- Route: `admin/operations.blood:970` (`Operation.Cart`, `Standard.Cart`,
  `Authenticated`, `Query`).
- Handler: `native/storage.blood:14` maps `CART` to `cart_get`.
- SQL: `shop.cart_get` at `native/sql/20_cart.sql:46`.
- Response: full cart document including `id`, `email`, `customer`, `metadata`,
  `locale`, `sales_channel_id`, `shipping_address`, `billing_address`,
  `region_id`, `region`, `currency_code`, `version`, `completed`, `quote`,
  `payment_collection`, `items`, `shipping_methods`, `promotions`,
  `discount_subtotal`, `discount_tax_total`, `item_subtotal`, `item_tax_total`,
  `item_total`, `shipping_subtotal`, `shipping_tax_total`, totals via
  `shop.checkout_totals`.
- Rejects: unknown cart (404), non-owner (404), completed cart mutation (409 via
  `shop.owned`), cross-tenant (404 via `shop.cart_access`).
- Native HTTP checks: `native/http/cart.blood:3-52` (`native_cart_details`),
  `native/http/cart.blood:148-235` (`native_cart`).

### Cart update (POST /store/carts/:id) - COVERED

- Route: `admin/operations.blood:1026` (`Operation.ContactUpdate`,
  `Standard.ContactUpdate`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:54` maps `CONTACT_UPDATE` to `contact`.
- SQL: `shop.contact` at `native/sql/66_contacts.sql:99`.
- Response: updated cart via `shop.cart_get`.
- Rejects: unknown region (404), shipping address country outside region
  (400 `invalid_data`), unknown channel (422), invalid email/locale/metadata
  (400), channel with ineligible lines (400), metadata over 2048 bytes (400).
- Native HTTP checks: `native/http/cart.blood:3-52` (`native_cart_details`),
  `native/http/cart.blood:110-146` (`native_cart_channel_update`).
- Upstream parity: `upstream/parity/store-carts/ranges.json` covers region,
  address and channel cases listed above.

### Line add (POST /store/carts/:id/line-items) - COVERED

- Route: `admin/operations.blood:972` (`Operation.Line`, `Standard.Line`,
  `Authenticated`, `BodyQuery`, `Optional`).
- Handler: `native/storage.blood:15` maps `LINE` to `add_line`.
- SQL: `shop.add_line` at `native/sql/21_lines.sql:52`.
- Response: updated cart via `shop.line_changed` -> `shop.cart_get`.
- Rejects: unknown variant (404), no price (400 `invalid_data` or 404),
  quantity 0 deletes the line, quantity > 100 (409), insufficient stock
  (`insufficient_stock`), non-owner (404), completed cart (409).
- Native HTTP checks: `native/http/cart.blood:79-108` (`native_cart_line_metadata`),
  `native/http/cart.blood:148-235` (`native_cart`).
- Upstream parity: `upstream/parity/store-lines/ranges.json` covers cart.spec.ts
  lines 957-1005, 1007-1312, 1314-1476.

### Line update (POST /store/carts/:id/line-items/:id) - COVERED

- Route: `admin/operations.blood:1018` (`Operation.LineitemUpdate`,
  `Standard.LineitemUpdate`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:16` maps `LINEITEM_UPDATE` to `edit_line`.
- SQL: `shop.edit_line` at `native/sql/21_lines.sql:148`.
- Response: updated cart via `shop.line_changed`.
- Rejects: unknown line (404), quantity 0 delegates to `delete_line`,
  metadata over 1024 bytes (400), insufficient stock, non-owner (404).
- Native HTTP checks: `native/http/cart.blood:79-108` (`native_cart_line_metadata`).
- Upstream parity: `upstream/parity/store-lines/ranges.json` covers cart.spec.ts
  line 2885-2948.

### Line delete (DELETE /store/carts/:id/line-items/:id) - COVERED

- Route: `admin/operations.blood:1020` (`Operation.LineitemRemove`,
  `Standard.LineitemRemove`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:17` maps `LINEITEM_REMOVE` to `delete_line`.
- SQL: `shop.delete_line` at `native/sql/21_lines.sql:200`.
- Response: `{ cart: {...}, id, object: "line-item", deleted: true, parent }`.
- Rejects: unknown line (404), non-owner (404).
- Native HTTP checks: `native/http/cart.blood:148-235` (`native_cart`).
- Upstream parity: `native/cart.test.mjs` checks cross-cart rejection and
  same-cart repricing. `upstream/native/ownership.test.mjs` covers buy-get
  repricing on delete.

### Cart quote (POST /store/carts/:id/quote) - COVERED

- Route: `admin/operations.blood:974` (`Operation.Quote`, `Standard.Quote`,
  `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:18` maps `QUOTE` to `quote`.
- SQL: `shop.quote` at `native/sql/22_quote.sql:1`.
- Response: updated cart with `quote` populated via `shop.cart_get`.
- Rejects: invalid email/country/address (400), non-owner (404), completed
  cart (409), delivery choice mismatch (400).
- Native HTTP checks: `native/http/cart.blood:148-235` (`native_cart`).

### Cart complete (POST /store/carts/:id/complete) - COVERED

- Route: `admin/operations.blood:976` (`Operation.Complete`, `Checkout`,
  `Authenticated`, `Body`, `Required`).
- Handler: `native/storage.blood:262-301` (`execute_checkout`).
- SQL: `shop.checkout` at `native/sql/30_checkout.sql:1`.
- Response: `{ decision: "applied" }` then `shop.order_get`.
- Rejects: stale version (412), missing quote (412), unauthorized payment
  (various), insufficient stock, promotion limit exceeded, campaign ended,
  empty cart, missing shipping for physical items, shipping profile mismatch.
- Native HTTP checks: `native/http/cart.blood:54-77` (`native_pending_cart`),
  `native/http/currency_checkout.blood`, `native/http/variant_checkout.blood`.
- Upstream parity: `upstream/parity/store-promotions/ranges.json` covers
  cart.spec.ts lines 3333-3545, 7747-7861, 8771-8784.
  `upstream/parity/store-promotion-lifecycle/ranges.json` covers 3547-3676.

### Shipping methods (POST /store/carts/:id/shipping-methods) - COVERED

- Route: `admin/operations.blood:1176` (`Operation.DeliverySelect`,
  `Standard.DeliverySelect`, `Authenticated`, `BodyQuery`, `Optional`).
- Handler: `native/storage.blood:56` maps `DELIVERY_SELECT` to `delivery_select`.
- SQL: `shop.delivery_select` at `native/sql/67_delivery.sql:293`.
- Response: updated cart via `shop.cart_get`.
- Rejects: unknown option (404), option not valid for cart (400), non-owner
  (404), completed cart (409).
- Native HTTP checks: `native/http/delivery.blood`.
- Upstream parity: `upstream/parity/store-shipping/ranges.json`,
  `upstream/parity/store-shipping-calculated/ranges.json`.

### Taxes (POST /store/carts/:id/taxes) - COVERED

- Route: `admin/operations.blood:1178` (`Operation.DeliveryTaxes`,
  `Standard.DeliveryTaxes`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:57` maps `DELIVERY_TAXES` to `delivery_taxes`.
- SQL: `shop.delivery_taxes` at `native/sql/67_delivery.sql:372`.
- Response: updated cart via `shop.cart_get`.
- Rejects: non-owner (404), completed cart (409).
- Native HTTP checks: `native/http/delivery.blood`.
- Upstream parity: `upstream/parity/store-cart-tax-data/ranges.json` covers
  cart-tax-data.spec.ts lines 94-137.

### Promotions add (POST /store/carts/:id/promotions) - COVERED

- Route: `admin/operations.blood:1180` (`Operation.DeliveryAdd`,
  `Standard.DeliveryAdd`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:58` maps `DELIVERY_ADD` to `delivery_add`.
- SQL: `shop.delivery_add` at `native/sql/67_delivery.sql:421` ->
  `shop.cart_change_promotion_codes` at `native/sql/21_promotions.sql:119`.
- Response: updated cart via `shop.cart_get`.
- Rejects: unknown code (400), promotion limit exceeded, campaign budget
  exhausted, non-owner (404), completed cart (409).
- Native HTTP checks: `native/http/cart.blood`,
  `upstream/parity/store-promotion-lifecycle/`.
- Upstream parity: `upstream/parity/store-promotion-lifecycle/ranges.json`
  covers 8401-8464, 8724-8743. `upstream/parity/store-concurrent-promotions/`
  covers concurrent-promotions.spec.ts lines 43-104.

### Promotions clear (DELETE /store/carts/:id/promotions) - COVERED

- Route: `admin/operations.blood:1182` (`Operation.DeliveryClear`,
  `Standard.DeliveryClear`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:59` maps `DELIVERY_CLEAR` to `delivery_clear`.
- SQL: `shop.delivery_clear` at `native/sql/67_delivery.sql:445`.
- Response: updated cart via `shop.cart_get`.
- Rejects: non-owner (404), completed cart (409).
- Upstream parity: `upstream/parity/store-promotion-lifecycle/ranges.json`
  covers 8789-8866.

### Customer link (POST /store/carts/:id/customer) - COVERED

- Route: `admin/operations.blood:1188` (`Operation.LinkCustomer`,
  `Standard.LinkCustomer`, `Authenticated`, `Body`, `Optional`).
- Handler: `native/storage.blood:55` maps `LINK_CUSTOMER` to `link_customer`.
- SQL: `shop.link_customer` at `native/sql/66_contacts.sql:246`.
- Response: updated cart via `shop.cart_get`.
- Rejects: non-empty body (400), non-owner (404), completed cart (409).
- Upstream parity: `upstream/parity/store-cart-customer/ranges.json` covers
  cart.spec.ts lines 8885-8891, 8893-8906, 8908-8925, 8927-8961, 8963-9004.

### Field selection (?fields=) - PARTIAL

- Route: `admin/operations.blood:970-971` (Query schema allows `fields`).
- SQL: `shop.cart_get` at `native/sql/20_cart.sql:46` recognizes only
  `+region.created_at` (line 71). Region metadata is excluded from the
  response (line 68: `shop.region_doc(r, false)`).
- Native HTTP checks: `native/http/cart.blood:25-29` (`native_cart_details`)
  verifies `+region.created_at` is present and `+region.metadata` is absent.
- Upstream parity: `upstream/parity/store-cart-allowed-fields/` is absent;
  `upstream/cart/cart-fields.mjs` covers the two allowed-fields cases.
- Gap: Medusa's `?fields=` supports arbitrary expansion (`+items.*`,
  `+items.adjustments`, `+region.*`, etc.). Native supports only
  `+region.created_at`.

### Cart totals - PARTIAL

- SQL: `shop.checkout_totals` at `native/sql/20_cart.sql:3` computes
  `subtotal`, `discount_total`, `tax_total`, `shipping_total`, `total`.
  `shop.cart_get` includes `item_subtotal`, `item_tax_total`, `item_total`,
  `shipping_subtotal`, `shipping_tax_total`, `discount_subtotal`,
  `discount_tax_total`, `original_*` variants.
- Native HTTP checks: `native/http/cart.blood:174-191` verifies totals match
  expected values after quote.
- Gap: Medusa's `cart-totals-query.spec.ts` exercises `query.graph` field
  projection for computed totals. Native has no equivalent internal query
  layer; totals are computed in `shop.cart_get` and returned in the HTTP
  response. The 5 declarations in `cart-totals-query.spec.ts` are not
  applicable to the native HTTP implementation.

### Completed carts - PARTIAL

- SQL: `shop.cart_get` at `native/sql/20_cart.sql:46` returns completed carts
  (line 76: `'completed', c.completed_at IS NOT NULL`). `shop.cart_access`
  at `native/sql/00_core.sql:28` does not filter completed carts.
- SQL: `shop.owned` and `shop.owned_read` at `native/sql/00_core.sql:36-54`
  reject completed carts with 409 for mutations.
- Native HTTP checks: `native/http/cart.blood:54-77` (`native_pending_cart`)
  verifies completed cart cannot be modified.
- Gap: Medusa's `GET /store/carts/:id` returns completed carts. Native does
  the same. However, the native implementation does not expose a separate
  endpoint for listing completed carts or querying completed cart history
  beyond the order list.

### Translations - COVERED

- SQL: `shop.cart_translation` at `native/sql/19_cart_display.sql:1`,
  `shop.cart_line_display` at `native/sql/19_cart_display.sql:10`.
- Response: translated `title`, `product_title`, `product_description`,
  `variant_title`, `tax_lines[].description`, `shipping_methods[].name`.
- Upstream parity: `upstream/parity/store-cart-translation/ranges.json`
  covers all 17 declarations in `cart-translation.spec.ts`.

### Tax data - COVERED

- SQL: `shop.cart_line_display` at `native/sql/19_cart_display.sql:10`
  includes `tax_lines[].data` from `public.cart_line_item_tax_line`.
- Upstream parity: `upstream/parity/store-cart-tax-data/ranges.json` covers
  cart-tax-data.spec.ts lines 94-137.

### Concurrent promotions - COVERED

- SQL: `shop.cart_change_promotion_codes` at
  `native/sql/21_promotions.sql:119` uses `shop.pricing_lock_promotions`
  to serialize concurrent applications.
- Upstream parity: `upstream/parity/store-concurrent-promotions/ranges.json`
  covers concurrent-promotions.spec.ts lines 43-104.

### Line item ownership - COVERED

- SQL: `shop.delete_line` at `native/sql/21_lines.sql:200` calls
  `shop.owned` to verify ownership before deletion. Cross-cart deletion
  returns 404.
- Native HTTP checks: `native/cart.test.mjs` verifies cross-cart rejection
  and same-cart repricing.
- Upstream parity: `upstream/native/ownership.test.mjs` covers buy-get
  repricing on delete.

## Summary

The native implementation covers the core cart lifecycle: creation, retrieval,
update, line add/update/delete, quote, complete, shipping methods, taxes,
promotions add/clear, customer link. Field selection is limited to
`+region.created_at`. Cart totals are computed in `shop.cart_get` and returned
in the HTTP response, but the native implementation has no equivalent to
Medusa's `query.graph` internal query layer. Completed carts are readable via
`GET /store/carts/:id` but not modifiable (409). Translations, tax data,
concurrent promotions and line item ownership are covered.

## Five concrete absent behaviors

1. **General field selection**: Medusa's `?fields=` supports arbitrary
   expansion (`+items.*`, `+items.adjustments`, `+region.*`). Native supports
   only `+region.created_at`.

2. **query.graph cart totals**: Medusa's `cart-totals-query.spec.ts` exercises
   an internal query layer for computed totals with field projection. Native
   has no equivalent; totals are computed in `shop.cart_get` and returned in
   the HTTP response.

3. **Completed cart listing**: Medusa may expose completed carts via list
   endpoints or admin queries. Native does not expose a separate endpoint for
   listing completed carts beyond the order list.

4. **Shipping method auto-removal**: Medusa's cart.spec.ts lines 1903 and
   5259 verify that invalid shipping methods are auto-removed when cart totals
   change or items are removed. Native's `shop.contact` and `shop.line_changed`
   do not auto-remove shipping methods.

5. **Promotion context hook**: Medusa's cart.spec.ts lines 9338-9517 exercise
   a `refreshCartItemsWorkflow` hook that runs after promotions are applied.
   Native has no equivalent hook mechanism.
