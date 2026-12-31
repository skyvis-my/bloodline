# Admin API

See [all registered routes](../admin/routes.blood) and the [Medusa comparison](COVERAGE.md). The table below covers the original checkout flow. The expanded ten-request flow is exercised in the [comparison client](../../../extensions/borm/commerce/medusa.mjs).

Updating contact details through POST /store/carts/{id} requires a current payment session before completion. Line edits, delivery changes and coupon changes invalidate earlier sessions by advancing the cart version. Use POST /store/carts/{id}/promotions with a single code. Active tenant promotion rules take precedence over campaigns, followed by the application callback. An inactive matching rule rejects the coupon.

All endpoints require a verified identity. Staff routes also require the admin flag. The tenant always comes from the identity hook. Cart reads and mutations require the owning subject. Staff may retrieve orders in their own tenant.

| Method and path | Behavior |
|---|---|
| GET /store/products | List products in ID order |
| GET /store/products/{id} | Retrieve one product with stock and unit price |
| POST /store/carts | Open an empty version-one cart |
| GET /store/carts/{id} | Read current lines, version and optional quote |
| POST /store/carts/{id}/line-items | Set `{"product_id":"tea","quantity":2}`. Use zero to remove. Maximum 99 |
| POST /store/carts/{id}/quote | Set email, address, country and coupon. Returns the new version and price breakdown |
| POST /store/carts/{id}/complete | Submit an empty request with both receipt headers |
| GET /store/carts/{id}/complete/status | Confirm the receipt with the original headers |
| GET /store/orders/{id} | Read the price and item snapshot using the cart ID |
| POST /admin/stock-locations | Submit `{"name":"North","address":{"address_1":"Main","country_code":"US"}}` or an array of up to 100 such objects. The address is optional |
| POST /admin/stock-locations/{id} | Rename a site or update address fields. A shipping origin requires a two-letter country code |
| POST /admin/products | Create `{"id":"mint","title":"Mint","unit_price":250,"stock":2}` |
| POST /admin/products/{id}/stock | Replenish with `{"quantity":3}`. Each submission increments stock |
| POST /admin/orders/{id}/fulfillment | Set `{"status":"shipped"}`, then delivered, or cancel a placed order |
| GET /admin/events | Read the latest 100 outbox entries for this tenant |

## Native fulfillment and cancellation

For split shipments, create a fulfillment with `POST /admin/orders/{id}/fulfillments`. Delivering the first shipment leaves the order in `shipped` while any line has undelivered units. You can then create the next fulfillment for the remaining quantities.

Cancelling a placed order restores the inventory consumed by its current version and refunds the outstanding offline capture once. Active item-level fulfillments or an external payment in progress can block cancellation with HTTP 409. See the [native order checks](../native/admin/orders/ops.blood) for examples.

## Order transfers

A registered shopper can request a guest order with `POST /store/orders/{id}/transfer/request` and an empty JSON object. The guest receives an approval code at the original order email. Submit `{"token":"<code>"}` to `POST /store/orders/{id}/transfer/accept` or `/decline` without a bearer. The code expires after 24 hours. The first decision consumes it. The requester can withdraw the pending request through `POST /store/orders/{id}/transfer/cancel`. A transfer leaves the payment and cart with the original buyer.

An admin can assign an order immediately to a guest with `POST /admin/orders/{id}/transfer/guest` and `{"email":"guest@example.test"}`. This finds or creates a guest in the current tenant, updates the order email and records a confirmed change. For an existing registered customer, use `POST /admin/orders/{id}/transfer` with `customer_id` to request acceptance.

Run `sh examples/commerce/run.sh native contracts account` to check these flows against a temporary database. The test mailbox reads only queued approvals for the fixture address. The tests send no external email.

## Quote and commit

A line edit clears the quote. Quote with `{"email":"alice@example.test","address":"1 Main St","country":"us","coupon":"SAVE10"}`. Use an empty coupon string for regular pricing. Two teas cost 2,400 cents. The example deducts 240, computes 108 tax on the discounted goods and adds 300 delivery, for a total of 2,568 cents. The promotion caps savings at 500 cents and preserves a minimum payable goods value of 1,000 cents. Standard shipping is free from 3,000 discounted cents.

Send a unique `Idempotency-Key` and strong quoted `If-Match` using the returned quote version. Submission returns applied or replayed. After a lost response, use the same key and original version on the status endpoint. For a scoped cart, also send the original active storefront key. The status GET checks the cart owner and current channel membership without requiring the checkout body. Confirmed means the transaction committed. An absent receipt can still be in flight. Retry the same intent with unchanged headers. A different cart or version under an existing key conflicts.

Invalid input returns 400, denial 403, a missing or out-of-scope record 404, stock or transition conflicts 409, a stale or unquoted checkout 412 and a database failure 503. Clients should reconcile uncertain writes. A commit failure returns 503 with outcome_unknown. Keep the original key and reconcile before generating another one.

## Persistence and route policy

The integration runner verifies the baseline database before starting the extended admin cases. This keeps the original order, stock and event counts meaningful when a later test captures a payment or places another order. The second phase has [separate database checks](../storefront/sql/extension_evidence.sql).

The [Critical adapter](../../../extensions/critical/runtime/postgres.blood) validates JSON on unkeyed writes in the transaction setup statement. Keyed requests validate through the receipt claim. [Fulfillment](../admin/fulfillment/fulfilladmin.blood) and [order edits](../admin/operations/orderactions.blood) use the shared versioned status transition. A mismatch distinguishes an absent tenant record, a stale version and a disallowed current state.

## Admin collections

Create a collection through `POST /admin/collections` with a title and optional handle and external ID. When the handle is omitted, Admin lowercases the title and replaces runs of whitespace with hyphens. A title change keeps the handle stable. Use `POST /admin/collections/{id}/products` with an `add` array, a `remove` array or both. All IDs must belong to the current tenant. The default batch response contains product IDs. Request `?fields=*products` for objects with ID, title and collection ID. The same expansion works on Admin collection detail and update requests.

The [collection reader](../admin/catalog/collectionread.blood) uses Critical and Borm to scope the root by tenant, kind and ID. The join also checks the product tenant. As in the [pinned Medusa Admin GET handler](https://github.com/medusajs/medusa/blob/099ee0fc6e36300f7b5d654fbfd157ab573014e9/packages/medusa/src/api/admin/collections/%5Bid%5D/route.ts), a missing collection returns HTTP 200 with `{}`. Missing updates return 404. Admin still supports multiple collection memberships and requires removing links before deleting a collection. The [upstream tests](../upstream/README.md) document the behavior checked against Medusa.

## Region discovery

Create a region with `POST /admin/regions` and `{"name":"United Kingdom","currency_code":"gbp"}`. Replace its provider links using `POST /admin/regions/{id}` and `{"payment_providers":["pp_system_default"]}`. An empty array clears the links. Store list and detail requests accept `?fields=*payment_providers`. The configured delivery region remains available without a registry entry. Checkout still uses the configured delivery rate and offline payment flow.

Cart creation accepts an empty request or a registered `region_id` with optional `email`. The selected region is scoped to the shopper’s tenant. Request `?fields=%2Bregion.created_at` on the cart to include the region timestamp. Unlisted additive fields are omitted.

## Variant carts and automatic gifts

A USD cart can also start with `region_id`, `sales_channel_id`, optional `email` and an `items` array of `{variant_id, quantity}` pairs. The channel must be configured for the tenant and carry each published product. Sizes or other variant combinations have separate line IDs. Adding the same variant with different `metadata` creates separate lines, for example two different engravings. Matching JSON objects merge regardless of key order. Metadata is limited to 1,024 bytes in PostgreSQL JSONB text form. Posting a matching variant and metadata to `/store/carts/{id}/line-items` increments its quantity. Posting to the line ID sets the quantity. Deleting by line ID returns the repriced cart in `parent`. Each change invalidates the previous quote.

The [buy-get example](../upstream/cart/line-ownership.mjs) registers a 100% automatic discount for one gift unit when a different qualifying product is present. It uses exact product ID rules. Unsupported methods are rejected. Cart totals and variant line prices use major currency units. Legacy product prices, quote amounts and stored order prices use minor units.

For unlinked variants, checkout aggregates quantities across personalized lines and deducts the product’s shared stock. Cancellation restores the aggregate from the order snapshot. The [owner lock](../../../extensions/critical/runtime/commands/operations.blood) builds a Borm query with mandatory tenant, subject and ID predicates for cart, transfer and return operations.

## USD quantity pricing

The [paired example](../upstream/pricing/tier-fixture.mjs) publishes one shirt at USD 4,000 and sends these prices to `POST /admin/price-lists` with the actual variant ID.

```json
{
  "title": "Volume sale",
  "type": "sale",
  "status": "active",
  "prices": [
    {"variant_id":"YOUR_VARIANT_ID","amount":3799,"currency_code":"usd","min_quantity":3,"max_quantity":4},
    {"variant_id":"YOUR_VARIANT_ID","amount":3599,"currency_code":"usd","min_quantity":5}
  ]
}
```

Thresholds apply to the merged quantity on one line. Different personalizations stay separate. Both ends of a range are inclusive. Omitting the upper bound leaves the range open. Ranges within the same list, region and variant cannot overlap. The lowest matching active sale below the base price wins. The original amount appears as `compare_at_unit_price` while the discount applies.

A variant’s own prices can also declare these bounds and a `rules.region_id`. A regional base price wins over a matching currency base price. Set `is_tax_inclusive` through `POST /admin/price-preferences` with `attribute` set to `currency_code` or `region_id` and `value` set to the corresponding identifier. Currency preferences apply to currency prices. Region-specific prices use the region preference and default to tax exclusive. The quote adds tax only to the exclusive share after automatic gifts and proportional coupon allocation.

The cart response uses USD amounts for variant prices. Quotes and persisted order lines use cents. If the effective amount, quantity, automatic savings or tax treatment changes after quoting, checkout returns 412 and requires a fresh quote. Currency conversion remains open.

## Inventory components

Set a managed variant’s `inventory_items` to an array such as `[{"inventory_item_id":"bottle","required_quantity":3}]`. The [inventory example](../upstream/locations/inventory.mjs) shows how to register the item, create location levels and associate the warehouse with a sales channel. Link different items to variants for independent stock or reuse an item across several packs. Admin uses the inventory handle as its SKU.

A whole cart line can draw fractional stock. For example, four packs with `required_quantity` of 0.25 use one pound. Use `stocked_quantity` to set decimal stock at a location. Admin checks combined demand when adding lines and rechecks it during checkout. PostgreSQL stores component amounts as numeric values with up to nine decimal places.

Checkout reserves components at eligible locations in location ID order. A missing component rolls back the entire checkout. Active reservations appear under `GET /admin/reservations`. Cancellation releases the recorded holds and shipment consumes them. An operator cannot replace or delete a level with active checkout holds. An empty JSON object on completion requests the order document. A bodyless completion retains the receipt response. Both require the quote version and idempotency key.

## Store locales

Register a locale with `POST /admin/locales` and a body such as `{"locale":"en-US","name":"English (United States)"}`. The code serves as the display name when the name is omitted. Send `{"supported_locales":[{"locale_code":"en-US"}]}` to `POST /admin/stores/{id}` to replace the supported list. An empty array clears it. Unknown and duplicate codes reject the entire update.

`GET /store/locales` returns code and name pairs in configured order. Admin chooses the first active store by ID within the authenticated tenant. If no store is active, the list is empty.

## Store product and cart channels

Use `GET /store/products`, `GET /store/products/{id}`, `GET /store/product-variants` or `GET /store/product-variants/{id}` for published products and variants. A bearer identity selects the tenant. With no additional header the routes use that tenant’s configured store channels. To select channels for a particular storefront, create a publishable record through `POST /admin/api-keys`, add channel IDs with `POST /admin/api-keys/{id}/sales-channels` and pass its public ID as `x-publishable-api-key`. This ID does not authenticate the request. An invalid or revoked ID is denied.

Send the same header when creating and using the cart. Admin records the key ID on creation and checks the owner, current channel membership and key status before serving the cart. With one associated channel Admin can infer the channel. Supply `sales_channel_id` explicitly when the key has several. Changing a cart’s channel clears the quote and must leave all current lines eligible. With a key, a shopper can also submit just the email address to update contact information.

Use repeated `sales_channel_id[]` filters to narrow the key’s scope. The inventory calculation counts each eligible location once and divides each component’s available units by its required quantity. The limiting component determines how many kits can be sold. `fields=inventory_quantity` returns the ID and quantity. `fields=+calculated_price` adds the USD variant price to the default fields. Pass `quantity` from 1 through 99 to preview a tier. Non-USD conversion remains outside this projection.

## Backorders

Set `allow_backorder` to true on a linked variant at publication, or send `{"allow_backorder":true}` to `POST /admin/products/{id}/variants/{variant}`. The Critical tenant filter and Borm update bind that change to the product and variant in the current tenant.

A customer can add an enabled variant before the warehouse has a stock level. Checkout requires an eligible level, which can start at zero. Ordinary lines take available stock first. A shortage on an enabled line creates a reservation and makes available stock negative. For example, ordering three units with one stocked leaves two outstanding. Cancellation returns availability to one. To ship, set `stocked_quantity` to cover outstanding reservations at each affected level. Both shipping paths wait until the entire level has recovered, including reservations for other orders.

## Editing claims and exchanges

Use the draft's version as a quoted `If-Match` value and supply a distinct `Idempotency-Key` for each edit. A successful edit increments the version. The returned `order_preview` shows the purchased lines and the proposed actions. Use an action's `id` on the corresponding detail route to edit or remove it.

| POST suffix under /admin/claims/{id} or /admin/exchanges/{id} | Example body |
|---|---|
| claim-items (claims only) | `{"items":[{"id":"tea","quantity":1,"reason":"wrong_item"}]}` |
| inbound/items | `{"items":[{"id":"tea","quantity":1}],"location_id":"west"}` |
| outbound/items | `{"items":[{"variant_id":"large","quantity":1}]}` |
| inbound/shipping-method or outbound/shipping-method | `{"shipping_option_id":"dispatch","custom_amount":400}` |

Admin identifies purchased lines by product ID. The Borm update built by `critical.status_change` checks tenant, ID and prior state. `bf_pg_tx.versioned` adds the expected version guard. The [action validator](../admin/migrations/50-59/55_actions.sql) checks the complete batch under that lock. A failed command rolls back the version and the receipt. The [HTTP tests](../storefront/admin/admin_modules.blood) retry a corrected batch with the same key.

Draft previews retain the original order and list proposed changes separately. Requesting a draft changes its state only. Financial settlement, replacement fulfillment and recalculated Medusa order totals are outside this workflow.

## Receiving a return

Create a draft with `POST /admin/returns` and an `order_id` for a delivered order. Use an idempotency key on creation and each subsequent command. Include the quoted current version in `If-Match` after creation. The [integration client](../storefront/admin/admin_returns.blood) exercises all 19 draft and receiving operations.

1. Add lines to `/{id}/request-items` with `{"items":[{"id":"tea","quantity":2}]}`. An optional `/{id}/shipping-method` uses the same payload as the claim workflow.
2. POST to `/{id}/request` to submit. DELETE on that path withdraws a draft and permits a new request for the order.
3. POST to `/{id}/receive` to start counting. Record intact units at `/{id}/receive-items` and rejected units at `/{id}/dismiss-items`. DELETE on `/{id}/receive` discards both counts and preserves the request.
4. POST to `/{id}/receive/confirm` once all requested units are accounted for. This restores only received units to the tenant's product stock. A repeated command with its original key and version returns the replay decision.

Admin currently limits an order to one live return. Receipt confirmation requires a complete count. Location is recorded on the return, while stock is maintained at product level. Refunds are separate operations. This workflow does not automatically send notifications or issue payment refunds.

## Draft orders

Create a draft with `POST /admin/draft-orders`. The storefront accepts a region and customer with variant lines, for example `{"region_id":"reg_us","customer_id":"alice","items":[{"variant_id":"large","quantity":2}]}` when those fixtures exist. The original product format `{"subject":"alice","items":[{"product_id":"tea","quantity":1}]}` also works.

Use a new idempotency key and the current quoted version in `If-Match` for each subsequent mutation. Paths below are relative to `/admin/draft-orders/{id}`.

1. POST to `/edit` to open an edit. Add lines at `/edit/items`, set an existing line's quantity or price at `/edit/items/item/{item_id}`, and use `/edit/items/{action_id}` to revise or undo the proposed change. The preview exposes action IDs while the committed draft keeps its original lines.
2. POST to `/edit/shipping-methods` or `/edit/promotions` to propose delivery and discount changes. DELETE on `/edit` discards an open edit. POST to `/edit/request` and then `/edit/confirm` to commit it.
3. POST to `/convert-to-order` to reserve stock, evaluate the promotion and tax, invoke the configured payment hook and persist an order with the confirmed line prices. The transaction includes the draft link, audit, outbox and command receipt. A failed stock check leaves the draft open.

The storefront supports up to 20 catalog lines, one per product, one shipping method and one promotion. It cannot convert an empty draft. Custom non-catalog lines, stacking and multiple shipments remain unsupported. The [checkout benchmark](BENCHMARK.md) measures the storefront flow, while the [draft tests](../storefront/admin/admin_drafts.blood) exercise the admin workflow.

## Product batches and private files

`POST /admin/products/batch` accepts arrays named `create`, `update` and `delete`. Every product may occur once per batch. An unknown update target or a referenced deletion rolls back the whole request. A price change invalidates outstanding cart quotes. Existing orders and approved draft lines keep their snapshot prices. The local catalog uses one price in minor units per product. Inventory item deletion shares the product record.

To upload a private text file, POST `{"originalname":"items.csv","mime_type":"text/csv","size":42}` to `/admin/uploads/presigned-urls`. PUT exactly the declared number of UTF-8 bytes to the returned relative URL with the same content type. The local provider accepts text/plain, text/csv and application/json up to 2048 bytes. Treat the URL as confidential. Its grant expires after five minutes and permits one successful write. Read the resulting artifact with admin authorization at `/admin/uploads/{filename}`.

An admin can create or resend an invitation and deliver the returned one-time token privately. The intended customer posts to `/admin/invites/accept?token=…` using their existing authenticated profile. The address must match and the token expires after 24 hours. Acceptance creates a staff directory record. The host identity hook remains responsible for assigning runtime permissions.

## Customer-group sales

For a USD sale, pass `"rules":{"customer.groups.id":["<group-id>"]}` to `POST /admin/price-lists`. Every ID must name a distinct group in this tenant. A buyer can belong to any one of the listed groups. Optional `starts_at` and `ends_at` timestamps require a time zone. The start is inclusive and the end is exclusive.

The [same fixture](../upstream/pricing/tier-fixture.mjs) sets a USD 1,500 base price, a public sale at 350 and a VIP sale at 200. A registered member sees 200 in a variant preview. The cart starts at 350 until its owner posts `{}` to `/store/carts/{id}/customer`. Admin uses the authenticated subject and ignores email for membership. Linking invalidates the quote. Later line changes and checkout evaluate membership and the sale window again.

## Managing customer groups

Create a group with `POST /admin/customer-groups` and `{"name":"VIP","metadata":{"tier":1}}`. Names are unique per tenant. To patch metadata without changing membership, post only the changed keys under `metadata` to `/admin/customer-groups/{id}`. A JSON null is retained as the value of the key.

- Post `{"add":["alice"],"remove":["bob"]}` to `/admin/customer-groups/{id}/customers` to apply both changes atomically. Both subjects must be registered in the current tenant. Omit either array for a one-sided change. A subject may occur only once across the arrays.
- Use `GET /admin/customers?groups={id}` to list customers in that group or `GET /admin/customers/{id}?fields=*groups` for the inverse lookup.
- Use `GET /admin/customer-groups?q=vip&fields=*customers` for case-insensitive name search with customer expansion.
- Existing clients can still post `{"members":["alice"]}` to the membership endpoint to replace the whole set. An empty array clears it.

The [Admin cases](../upstream/customers/customer-groups.mjs) exercise both sides of the relationship. The [checkout regression](../upstream/pricing/tier-fixture.mjs) removes a buyer after quoting, checks for HTTP 412 and obtains a fresh public sale price.

## Admin customer profiles

Send `{"email":"guest@example.test"}` to `POST /admin/customers` to create a guest. Admin generates the customer ID. Guest email addresses are unique within a tenant, ignoring case. A host can still supply an explicit subject and the four original profile fields for a registered customer.

Post `{"first_name":"Morgan","metadata":{"plan":"silver"}}` to `/admin/customers/{id}` to patch the profile. Missing fields are retained. An empty string removes a metadata key. Use `GET /admin/customers?q=guest&fields=*addresses,*groups` for matching profiles and their relationships.

An Admin address can start with just a first or last name. Setting `is_default_billing` or `is_default_shipping` on creation transfers that default from the previous address in the same transaction. A partial address is a contact record. Checkout still requires its own delivery details.

## Store return requests

Use `POST /store/returns` as the shopper who placed the order. Supply the order ID and the fulfilled order line IDs. Each item accepts an optional `reason_id` and `note`. For example, a request for one unit can use the following body.

```json
{
  "order_id": "cart_example",
  "items": [{"id": "ordli_example", "quantity": 1, "note": "Unopened"}],
  "return_shipping": {"option_id": "so_example"}
}
```

Omit `return_shipping` when no shipping method is needed. A selected option must support returns and have a price in the order currency. A failed request leaves no draft behind. A successful request appears under `GET /admin/returns/{id}` and counts against the fulfilled quantity available to return. The older whole-order request with `order_id` and `reason` still requires delivery.

## Storefront profiles and addresses

After the host authenticates a customer, `POST /store/customers` accepts an email and optional profile fields. `GET /store/customers/me` includes the saved addresses. Post a partial update such as `{"first_name":"Morgan"}` to the same path. An attempted email, subject or account change rejects the entire update.

Create an address with `POST /store/customers/me/addresses` and a payload such as `{"first_name":"Morgan","address_1":"1 Main St","city":"Austin","country_code":"us","is_default_shipping":true}`. The response contains the updated customer. Use the address ID for GET, POST and DELETE under the same path. The original whole-address payload with `name` and `line1` retains its legacy response.

The list supports `q`, `city`, `postal_code`, `country_code`, `offset` and `limit`. The default page size is 50. Filters apply before counting, and the count includes every matching address before pagination. See the [paired HTTP checks](../upstream/store/store-profile.test.mjs).

## Store payment sessions

The default native profile returns amounts in minor units throughout the storefront payment flow. A USD quote of 2568 represents $25.68. Collection creation, session creation and session updates all return 2568 in the corresponding `amount` fields, including the nested sessions. See the [native payment guide](../native/payments/README.md) for external authorization.

### Legacy comparison profile

Enable `pp_system_default` on a region, quote its cart, create a collection with `POST /store/payment-collections` and send `{"provider_id":"pp_system_default"}` to `/store/payment-collections/{id}/payment-sessions`. Admin checks the region again when completing the cart. A disabled provider returns HTTP 400. The existing `{"provider_id":"offline","offline":true}` request remains available for the host’s offline flow. Each collection can have only one current payment promise. Regional Store collections expose `amount` in major units, while legacy carts without a region keep their minor-unit `amount`. The Store collection creation response includes `amount_minor` in both cases.

Post `{"client_data":{"browser_info":{"language":"en-US"}}}` to the session’s URL. Subsequent requests merge top-level keys under `data.client` and preserve explicit nulls. Admin accepts the older `data` field as an alias and places it under the same client key. Provider-owned fields stay private. Capture freezes client updates. The nested `payment_collection.payment_sessions` amounts are in major currency units. The original singular `payment_session` amount remains in cents. These manual sessions do not authorize an external payment.
