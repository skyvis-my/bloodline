# Native commerce

[Run the example](../README.md#run-the-storefront) with `sh examples/commerce/run.sh serve`. The runner starts a fresh PostgreSQL database, a Blood HTTP server and a separate notification worker. It removes the database on shutdown.

## How requests reach PostgreSQL

[Bloodline](../admin/server.blood) resolves the registered route, actor and policy. Critical opens the transaction, handles command receipts and replay, and commits the business effects with the evidence. The runner stages [storage.blood](storage.blood) and [admin_bridge.blood](admin_bridge.blood) in the Admin package. Both pass bound parameters through Borm on the transaction connection.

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

The [variant checkout test](http/variant_checkout.blood) buys an admin-created variant that consumes multiple components. The order records its variant identity and the quantities drawn from each inventory level. Cancellation and returns use that snapshot after catalog links change. Competing checkouts lock stock in a consistent order. Backorders consume the available balance without taking reserved units.

The [member pricing tests](admin/pricing/checkout.blood) cover price-list eligibility, mixed product taxes and redemption limits. Linking the customer determines which group prices apply. Coupon usage and campaign budgets update inside the checkout transaction, so a stock failure rolls back the redemption.

## Worker

[Order placement and restocking](sql/52_event.sql) write a notification and enqueue Critical tasks in the same transaction. The [worker](worker/worker.blood) leases a task, renews the lease and uses Critical's transactional inbox to [commit a local notification](worker/dispatch.sql). A retry checks the durable effect and settles the task. The worker role can execute the delivery routines without direct access to the notification or task tables.

With providers disabled, email and webhook notifications remain pending after local handoff. When configured, the worker claims pending deliveries, calls the adapter and records success, retry or permanent failure. The payment adapter separately queues capture and refund intents in `provider_payment`. An HTTP 202 response indicates pending settlement. Only a confirmed payment result changes the ledger. See the [provider contracts](providers/README.md) for status codes, idempotency and configuration.

## Verification

* `sh examples/commerce/run.sh verify` runs [shared checkout scenarios](../prototype/checks/), [storefront tests](http/), the six admin suites and [database assertions](checks/). The [coverage check](../checks/coverage.blood) compares the operation numbers observed by the server with all 512 registered operations. The trace contains only numbers. A request can exercise a denial or a success, so coverage alone does not imply complete Medusa behavior.
* [Injected failures](fault.sql) interrupt checkout and capture. Two transaction-unavailable messages are expected. HTTP tests include concurrent commands, multi-item checkout, replay after shipment, stale versions and denied cross-tenant access.
* [Worker checks](worker/checks/) cover rollback, competing leases, retries, quarantine, inbox retirement and restart after the notification commits but before acknowledgment.
* `sh examples/commerce/run.sh models` also performs a [fresh upstream migration and service comparison](../prototype/medusa/README.md). The service read runs before the additional admin scenarios mutate the checkout fixtures.
* The [provider tests](providers/checks/run.sh) run against a loopback receiver on port 18662. Override it with `MARKET_MOCK_PORT`. They check repeated delivery keys and inject local failures after the receiver confirms capture and refund.
* `sh examples/commerce/run.sh migration` runs the [legacy import rehearsal](migration/README.md). The operator import is separate and refuses unsupported populated tables.

## Scope

The example uses fixture identities, USD, the tenant's default stock location and ground delivery. It supports customer-group sale prices, quantity and region eligibility, country-level product tax rules, and manual order coupons with usage or spend limits. Checkout does not calculate automatic, item-level, shipping or buy-get promotions, attribute budgets or province-specific rates. Upload storage is bounded UTF-8 text. The original database and regression suites remain available through `legacy verify`.
