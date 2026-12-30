# Native commerce

[Run the example](../README.md#run-the-storefront) with `sh examples/commerce/run.sh serve`. The runner starts a fresh PostgreSQL database, a Blood HTTP server and a separate notification worker. It removes the database on shutdown.

See [workload budgets](../../../extensions/borm/WORKLOADS.md) to opt into per-transaction tuning and admission with `BORM_WORKSPACE_MIB`.

## How requests reach PostgreSQL

[Bloodline](../admin/server.blood) resolves the registered route, actor and policy. Critical opens the transaction, handles command receipts and replay, and commits the business effects with the evidence. The runner stages [storage.blood](storage.blood) and [admin_bridge.blood](admin_bridge.blood) in the Admin package. Both pass bound parameters through Borm on the transaction connection.

For `POST /admin/orders/{id}/fulfillment`, send a single string field such as `{"status":"shipped"}`. The [Blood parser](../admin/fulfillment/fulfillment.blood) checks the body shape. Critical binds the tenant and Borm sends the actor, order ID and status as separate parameters. [PostgreSQL](sql/50_fulfill.sql) locks the order before checking the transition. Reuse the same `Idempotency-Key` for a retry and choose a new key for delivery. Reusing the shipping key for delivery returns HTTP 409.

[Storefront operations](sql/90_request.sql) and [admin operations](sql/91_admin.sql) write the Medusa tables in `public`. The admin dispatcher selects functions by the registered operation number. Path segments, headers, query filters and payloads are data. Critical handles the three command status operations. The private `shop` schema holds functions and sequences. The native profile never installs `market`.

The API validates publishable key handles against their active sales channels. Creating a scoped cart records the chosen channel. A detached key loses access to that cart. Tenant and shopper checks rely on the application's shared runtime role and the SQL functions. The example uses public fixture tokens.

## Admin workflows

| Area | Examples |
| --- | --- |
| [Catalog](admin/catalog/) | Products, variants, options, taxonomy, import and export, inventory, reservations and channel assignments |
| [Orders](admin/orders/) | Payments, refunds, fulfillment, cancellation, returns, claims and stock reconciliation |
| [Edits and customers](admin/edits/) | Draft conversion, versioned order changes, exchanges, customer groups, addresses and notes |
| [Pricing](admin/pricing/) | Price lists, campaign and coupon rules, tax settings, regions, currencies, stores and translations |
| [Shipping and staff](admin/shipping/) | Fulfillment sets, delivery zones, shipping options, users, invites, API keys, uploads and saved views |
| [Operations](admin/ops/) | Audit logs, search, workflow executions, notifications and event recovery |

The [pricing scenario](admin/pricing/storefront.blood) creates an admin price, coupon and tax rate and checks the resulting storefront quote. Changing the rate invalidates the quote before checkout can consume stock. HTTP amounts use cents. Medusa stores decimal currency units and corresponding raw values.

Managed variants draw from active stock levels owned by the tenant. A cart with a sales channel can draw only from locations linked to that channel. Link a location through `POST /admin/stock-locations/{id}/sales-channels` before accepting orders through the channel. Checkout satisfies stock-required lines first and uses the tenant's default location before other eligible locations in ID order. Backorders take the available balance after existing reservations.

The [variant checkout test](http/variant_checkout.blood) exercises split allocations, competing checkouts, reservation protection, and channel changes. Cancellation restores the quantities consumed from the original levels. Returns use those levels by default and can specify a receiving location. Dispatch location remains an explicit fulfillment choice.

[Draft conversion](checks/draft_stock.sql) reserves available units on the supplying inventory levels. Order edits replace these holds atomically, and cancellation releases them. The first shipment of each fulfillment consumes its units. Additional labels leave stock unchanged. Whole-order shipping uses the supplying warehouse. For reservations across locations, create a fulfillment at each supplying location. Each warehouse must supply all components for every unit it ships. If the first allocation splits a unit, the allocator tries other eligible warehouses, prioritizing required lines before backorders. It stops after 8,192 search steps to bound work under stock locks. An impossible allocation or exhausted search returns 409 and rolls back the reservation. A shipment that exceeds its warehouse's hold returns HTTP 409.

The [member pricing tests](admin/pricing/checkout.blood) cover price-list eligibility, mixed product taxes and redemption limits. Linking the customer determines which group prices apply. Coupon usage and campaign budgets update inside the checkout transaction, so a stock failure rolls back the redemption.

## Worker

[Order placement and restocking](sql/52_event.sql) write a notification and enqueue Critical tasks in the same transaction. The [worker](worker/worker.blood) leases a task, renews the lease and uses Critical's transactional inbox to [commit a local notification](worker/dispatch.sql). A retry checks the durable effect and settles the task. The worker role can execute the delivery routines without direct access to the notification or task tables.

With providers disabled, email and webhook notifications remain pending after local handoff. When configured, the worker claims pending deliveries, calls the adapter and records success, retry or permanent failure. The payment adapter separately queues authorization, capture and refund intents in `provider_payment`. An HTTP 202 response indicates pending settlement. Only a confirmed payment result changes the ledger. See the [provider contracts](providers/README.md) for status codes, idempotency and configuration.

## Verification

* `sh examples/commerce/run.sh verify` runs [shared checkout scenarios](../prototype/checks/), [storefront tests](http/), the six admin suites and [database assertions](checks/). The [coverage check](../checks/coverage.blood) compares the operation numbers observed by the server with all 513 registered operations. The trace contains only numbers. A request can exercise a denial or a success, so coverage alone does not imply complete Medusa behavior.
* [Injected failures](fault.sql) interrupt checkout and capture. Two transaction-unavailable messages are expected. HTTP tests include concurrent commands, multi-item checkout, replay after shipment, stale versions and denied cross-tenant access.
* [Worker checks](worker/checks/) cover rollback, competing leases, retries, quarantine, inbox retirement and restart after the notification commits but before acknowledgment.
* `sh examples/commerce/run.sh models` also performs a [fresh upstream migration and service comparison](../prototype/medusa/README.md). The service read runs before the additional admin scenarios mutate the checkout fixtures.
* The [provider tests](providers/checks/run.sh) run against a loopback receiver on port 18662. Override it with `MARKET_MOCK_PORT`. They check repeated delivery keys and inject local failures after the receiver confirms capture and refund.
* `sh examples/commerce/run.sh migration` runs the [legacy import rehearsal](migration/README.md). The operator import is separate and refuses unsupported populated tables. For shipped or canceled legacy orders with missing stock history, supply reviewed allocation evidence as described in the guide.

## Configure checkout

Create a cart with an optional `region_id` from `GET /store/regions`. The region sets the cart currency. The example accepts currencies with two decimal places and requires an exact price in that currency. It performs no exchange-rate conversion. A cart without a region still uses USD. The [regional checkout tests](http/currency_checkout.blood) cover Canadian prices, sale tiers, capture, partial refunds and stale prices.

After adding items and saving a shipping address, use `GET /store/shipping-options?cart_id={id}` to list eligible flat rates. Preview a rate with `POST /store/shipping-options/{option_id}/calculate` and a JSON object containing `cart_id`. Choose it with `POST /store/carts/{id}/shipping-methods` and an `option_id`, or include that field in the quote. Unconfigured USD carts keep the original Ground tariff. Other currencies need an eligible configured rate. If several apply, select one explicitly.

Send a quote to `POST /store/carts/{id}/quote`. For example, the [combined checkout test](http/currency_discounts.blood) uses a Canadian cart and two admin-created coupons.

```json
{
  "email": "alice@example.test",
  "country": "ca",
  "address": "1 Maple St",
  "option_id": "checkout-cad-ground",
  "coupons": ["CAD-DELIVERY", "CAD-GOODS"]
}
```

Use one of the following promotion fields.

* `coupons` accepts up to 16 distinct explicit codes. Merchandise offers apply before delivery offers. Within each group, explicit codes apply in request order and eligible automatic offers follow in code order. An empty array applies only automatic offers. The returned `quote.promotions` shows the discount for each offer. Medusa allows one shipping adjustment per method version, so multiple delivery discounts share that row.
* `coupon` preserves the original single-offer behavior. An explicit code takes priority. An empty string picks the highest eligible automatic discount, with ties resolved by code.

Once a cart has checkout details, send `{"promo_codes":["CAD-GOODS"]}` to
`POST /store/carts/{id}/promotions` to add codes or to `DELETE /store/carts/{id}/promotions`
to remove only the listed codes. Send the same body to `POST /store/carts/{id}` to replace
the selection. Use an empty array on replacement to clear it. These requests reprice the cart
and return a new quote. Send contact changes separately.

Buy-get offers apply to units already in the cart. Campaign budgets can count uses or spending across the campaign or by customer ID or normalized email. Checkout recalculates eligibility and redeems the offers in the same transaction as the order.

Each line uses one tax rate. The optional `province` falls back to the saved shipping address. [Province tax tests](admin/pricing/zones.blood) check product overrides, country fallback and a stale rate that leaves the rounded total unchanged.

Storefront cart, quote, order and payment-session responses report monetary amounts in minor units. Medusa stores payment amounts in major units internally. The quoted total is `subtotal - discount_total + tax_total + shipping_total`. Shipping is shown before delivery discounts. A line edit clears the quote, discounts, tax and shipping. Until the next quote, the cart shows current base prices in its currency. If a base price is missing, the subtotal and total are null.

Checkout copies the delivery destination and saved billing address onto the order. Later edits to customer addresses leave the order unchanged. Partial deliveries update the quantities on each line. The order remains shipped until every line is fully delivered.

Applying an order edit recalculates tax and replaces the stock allocation in the same transaction. Existing discounts stay with eligible original lines up to their revised value. Replacing the shipping option drops its discount. Orders with both merchandise and shipping discounts, active fulfillments or an incompatible stock snapshot reject the edit with HTTP 409.

## Example boundaries

The example uses public fixture identities and bounded UTF-8 uploads. Carrier-calculated prices need a separate integration. See [Stripe test authorization](payments/README.md) for the supported payment flow. The original database and regression suites remain available through `legacy verify`.
