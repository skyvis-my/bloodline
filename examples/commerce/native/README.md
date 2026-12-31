# Native commerce

## Native HTTP contracts

Run `sh examples/commerce/run.sh native contracts` from the repository root. The runner builds the Blood server, installs the native schema in a temporary PostgreSQL database, then runs the top-level [native HTTP tests](../upstream/native/) serially against that server. Node and npm are required for the test client. The application uses Bloodline and Borm.

To run a nested group in a fresh database, append its directory name to the command. Only files ending in `.test.mjs` in the selected directory run.

The command exits unsuccessfully on a failed assertion or fixture setup. Use [the source comparison](../upstream/README.md) separately to check the pinned Medusa excerpts.

[Run the example](../README.md#run-the-storefront) with `sh examples/commerce/run.sh serve`. The runner starts a fresh PostgreSQL database, a Blood HTTP server and a separate notification worker. It removes the database on shutdown.

See [workload budgets](../../../extensions/borm/WORKLOADS.md) to opt into per-transaction tuning and admission with `BORM_WORKSPACE_MIB`.

## HTTP workers and request tracing

The [server](../admin/server.blood) binds to loopback. Bloodline checks the process memory and descriptor budgets at startup, then divides the available connections between two workers. The process accepts at most 128 connections across both workers. They share one two-connection Borm pool. The database workspace budget controls transaction admission separately.

`MARKET_TELEMETRY` defaults to `off`. Set it to `access` for JSON access events on standard error, or `otlp` to also emit every request as an OTLP JSON span on standard output. Other values fail startup. The local runner also prints progress, so select the JSON lines with a `resourceSpans` field when processing its output.

```sh
MARKET_TELEMETRY=access sh examples/commerce/run.sh serve
MARKET_TELEMETRY=otlp sh examples/commerce/run.sh verify
```

Bloodline records route patterns, method, status and timing. It creates a fresh trace locally and returns the span ID in `X-Request-Id`. Retrying a keyed grant keeps its Critical receipt and receives a new request ID. The [HTTP check](http/observation.blood) exercises that distinction. The [span check](../checks/telemetry.blood) rejects reused IDs, inherited parents and fixture data in the export.

## Export the HTTP contract

Run `sh examples/commerce/run.sh openapi > /tmp/commerce.json` from the repository root. The [Blood exporter](../checks/openapi.blood) builds OpenAPI 3.1 from the same Bloodline mount as the server. It needs no running database or HTTP listener. Build messages go to standard error.

Look up a path and verb to find its operation ID, path parameters, body limit, authentication and command headers. The `x-critical` object records the mode, staff requirement, key requirement, version rule and representation replay window in seconds. The public feature flag default and signed upload have their own security declarations. Every body-enabled operation declares its media type and request schema. The [field registry](../checks/fields.json) pairs HTTP methods and route templates with JSON request and response properties. The exporter supplies the bounded command schemas directly and uses an explicit zero-property object for empty commands. Verification rejects missing operations, generic top-level objects and properties without a type or enum. Uploads use binary content. Responses distinguish JSON, CSV attachments, event streams and text errors. The inventory export notification supplies an authenticated CSV URL in `data.file.url`. Fetching the artifact by its original ID still returns JSON. Keyed writes can return a decision instead of the resource. The error list includes shared framework and commerce failures, so individual routes can return a subset.

When changing an operation, update its field registry entry or its bounded schema in the exporter and exercise the shape in a native HTTP scenario. Field descriptions cover the native examples and their tested variants. Optional projections and application metadata can carry additional fields. A declared property is optional unless listed in `required`. The registry describes the wire contract and does not authorize requests or replace the Blood and PostgreSQL validators. The [mount generator](../checks/mount.blood) copies the top-level response field names into the staged application. Bloodline checks JSON replies after response hooks. Undeclared or repeated top-level names fail closed, including on receipt replay. Empty projections remain valid. Event streams and the mixed CSV/JSON download use explicit handler-managed contracts. The backend still validates command input after access checks and owns the types and nested contents of each response. A rejected response does not undo committed work. Use the original idempotency key to check the outcome.

For a generic receipt probe, send the original `Command-Method` and `Command-Path`. Checkout status instead identifies the cart in the URL and requires `If-Match`. For cart creation, capture and refund, send an idempotency key and `Prefer: return=representation` to request a replayable response for 24 hours. Zero replay seconds still permits decision-only receipts on keyed commands.

## How requests reach PostgreSQL

[Bloodline](../admin/server.blood) resolves the registered route, actor and policy. Critical opens the transaction, handles command receipts and replay, and commits the business effects with the evidence. The runner stages [storage.blood](storage.blood) and [admin_bridge.blood](admin_bridge.blood) in the Admin package. Both pass bound parameters through Borm on the transaction connection.

For `POST /admin/orders/{id}/fulfillment`, send a single string field such as `{"status":"shipped"}`. The [Blood parser](../admin/fulfillment/fulfillment.blood) checks the body shape. Critical binds the tenant and Borm sends the actor, order ID and status as separate parameters. [PostgreSQL](sql/50_fulfill.sql) locks the order before checking the transition. Reuse the same `Idempotency-Key` for a retry and choose a new key for delivery. Reusing the shipping key for delivery returns HTTP 409.

[Credit grants](../admin/payments/credit.blood) and [transfer offers](../admin/localization/transfers.blood) also use tenant-bound Borm plans. The grant handler binds the parsed subject, currency, amount and note. The database locks the customer's USD balance before applying the grant. A rejected grant leaves its key available for correction. The [credit trial](http/native_study.blood) checks this with an unsupported currency and an unknown customer.

To make a transfer request retryable, send an `Idempotency-Key` with `POST /store/orders/{id}/transfer/request`. The [transfer trial](http/after.blood) cancels an offer and retries the original request. Critical returns the receipt without reopening the offer. A new offer needs a fresh key.

[Payment commands](admin_bridge.blood) distinguish a bodyless capture from a refund. A refund requires a reason. Omit `amount` to refund the remaining captured balance, or send a positive integer in minor units for a partial refund. Explicit `null` is invalid. The [CAD checkout trial](http/currency_checkout.blood) exercises both forms and retries the final refund after the balance reaches zero.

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

Managed variants draw from active stock levels owned by the tenant. A cart with a sales channel can draw only from locations linked to that channel. Link a location through `POST /admin/stock-locations/{id}/sales-channels` before accepting orders through the channel. Checkout satisfies stock-required lines first and uses the tenant's default location before other eligible locations in ID order. Channel-scoped orders containing explicit variants reserve components until dispatch. A backorder can make available stock negative. Shipping waits for replenishment and cancellation releases the hold without increasing physical stock. Simple products and unscoped carts debit available stock at checkout.

The [variant checkout test](http/variant_checkout.blood) exercises split allocations, competing checkouts, reservation protection, and channel changes. Cancellation restores the quantities consumed from the original levels. Returns use those levels by default and can specify a receiving location. Dispatch location remains an explicit fulfillment choice.

[Draft conversion](checks/draft_stock.sql) reserves available units on the supplying inventory levels. Order edits replace these holds atomically, and cancellation releases them. The first shipment of each fulfillment consumes its units. Additional labels leave stock unchanged. Whole-order shipping uses the supplying warehouse. For reservations across locations, create a fulfillment at each supplying location. Each warehouse must supply all components for every unit it ships. If the first allocation splits a unit, the allocator tries other eligible warehouses, prioritizing required lines before backorders. It stops after 8,192 search steps to bound work under stock locks. An impossible allocation or exhausted search returns 409 and rolls back the reservation. A shipment that exceeds its warehouse's hold returns HTTP 409.

The [member pricing tests](admin/pricing/checkout.blood) cover price-list eligibility, mixed product taxes and redemption limits. Linking the customer determines which group prices apply. Coupon usage and campaign budgets update inside the checkout transaction, so a stock failure rolls back the redemption.

## Worker

[Order placement and restocking](sql/52_event.sql) write a notification and enqueue Critical tasks in the same transaction. The [worker](worker/worker.blood) leases a task, renews the lease and uses Critical's transactional inbox to [commit a local notification](worker/dispatch.sql). A retry checks the durable effect and settles the task. The worker role can execute the delivery routines without direct access to the notification or task tables.

With providers disabled, email and webhook notifications remain pending after local handoff. When configured, the worker claims pending deliveries, calls the adapter and records success, retry or permanent failure. The payment adapter separately queues authorization, capture and refund intents in `provider_payment`. An HTTP 202 response indicates pending settlement. Only a confirmed payment result changes the ledger. See the [provider contracts](providers/README.md) for status codes, idempotency and configuration.

## Verification

* `sh examples/commerce/run.sh verify` runs [shared checkout scenarios](../prototype/checks/), [storefront tests](http/), the six admin suites and [database assertions](checks/). The [coverage check](../checks/coverage.blood) requires a 2xx response for each of the 513 operations. It also requires a 403 for each of the 512 guarded operations and a 400 for the signed upload endpoint. The trial records operation IDs and status codes. In OTLP mode it also records mounted methods and route templates. The verifier counts spans by method, template and status across restarts. It requires a span for every dispatched response and permits extra spans for requests rejected before dispatch. A successful response establishes that the operation ran. The scenario assertions check its data and effects.
* The [access checks](http/guards.blood) use Bloodline’s mounted route inventory. They expect HTTP 403 for shoppers on staff routes, staff accepting an invitation, and unknown identities on storefront routes. The upload endpoint uses a single-use grant and returns HTTP 400 when it is missing. The check runs before the business scenarios so these denials cannot depend on a previously created record.
* [Injected failures](fault.sql) interrupt checkout and capture. Two transaction-unavailable messages are expected. HTTP tests include concurrent commands, multi-item checkout, replay after shipment, stale versions and denied cross-tenant access.
* [Worker checks](worker/checks/) cover rollback, competing leases, retries, quarantine, inbox retirement and restart after the notification commits but before acknowledgment.
* `sh examples/commerce/run.sh models` also performs a [fresh upstream migration and service comparison](../prototype/medusa/README.md). The service read runs before the additional admin scenarios mutate the checkout fixtures.
* The [provider tests](providers/checks/run.sh) run against a loopback receiver on port 18662. Override it with `MARKET_MOCK_PORT`. They check repeated delivery keys and inject local failures after the receiver confirms capture and refund.
* `sh examples/commerce/run.sh migration` runs the [legacy import rehearsal](migration/README.md). The operator import is separate and refuses unsupported populated tables. For shipped or canceled legacy orders with missing stock history, supply reviewed allocation evidence as described in the guide.

### Critical verification profiles

The default trial runs without the optional settlement journal or a database workspace budget. Exercise both together with a disposable database from the repository root.

```sh
BORM_WORKSPACE_MIB=4096 MARKET_LEDGER=true sh examples/commerce/run.sh verify
```

The 4096 MiB setting is a test budget. [Borm admission](../../../extensions/borm/WORKLOADS.md) applies to participating transactions. The [settlement journal](ledger/README.md) tracks confirmed captures and refunds. It excludes store credit.

| What to verify | Where to check it |
| --- | --- |
| Receipt identity, committed credit grants and audit permissions | [Evidence after restart](checks/commerce_evidence.sql) and [receipt archival](checks/retention.sql) |
| Order versions, inventory contention and stock restoration | [Checkout](../prototype/checks/), [variant allocation](http/variant_checkout.blood) and [returns](checks/returns.sql) |
| Promotions, shipping charges and tax in the order currency | [Discounts](http/currency_discounts.blood) and [payment amounts](http/currency_checkout.blood) |
| Ownership changes and cancelled offers | [Transfer lifecycle](http/after.blood) |
| Authorization, capture, refund and settlement | [Authorization ordering](checks/authorization.sql), [provider retries](http/provider_payment.blood) and [ledger reconciliation](ledger/verify.sql) |
| Fulfillment, delivery and workflow recovery | [Dispatch evidence](checks/dispatch.sql), [worker leases](worker/checks/leases.sql), [restart replay](workflow/restart.blood) and [operator recovery](workflow/README.md) |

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

Create a cart with initial items, contact details and an optional locale in one request.
For example, the [cart checks](http/cart.blood) use the seeded tea variant.

```json
{
  "items": [{"variant_id": "variant_tea", "quantity": 2}],
  "email": "early@example.test",
  "shipping_address": {"country_code": "us", "city": "Austin", "address_1": "1 Maple St"},
  "metadata": {"gift": true},
  "locale": "en-US"
}
```

Use `POST /store/carts/{id}` to merge shopper metadata or change the locale. Sending
`null` clears either field. Shopper metadata is separate from the tenant and owner fields.
Cart reads use the locale for product and variant titles, tax descriptions and shipping
method names. Missing translations fall back to the original text. Changing only the
locale preserves the selected delivery method and quoted amounts. When the cart has
a region, the shipping country must belong to it. An invalid destination rejects the
whole update, including any email change in the same request.

Send `{"promo_codes":["CAD-GOODS"]}` when creating a cart or to
`POST /store/carts/{id}/promotions` to add codes or to `DELETE /store/carts/{id}/promotions`
to remove only the listed codes. Send the same body to `POST /store/carts/{id}` to replace
the selection. Use an empty array on replacement to clear it.

Before checkout, `cart.promotions` and each item's `adjustments` show eligible merchandise
discounts. Shipping discounts wait for a delivery quote. A quote without explicit coupon
fields uses the saved selection. Changing the selection on a quoted cart produces a new quote.

Buy-get offers apply to units already in the cart. Campaign budgets can count uses or spending across the campaign or by customer ID or normalized email. Checkout recalculates eligibility and redeems the offers in the same transaction as the order.

Each line uses one tax rate. The optional `province` falls back to the saved shipping address. [Province tax tests](admin/pricing/zones.blood) check product overrides, country fallback and a stale rate that leaves the rounded total unchanged.

Storefront cart, quote, order and payment-session responses report monetary amounts in minor units. Medusa stores payment amounts in major units internally. The quoted total is `subtotal - discount_total + tax_total + shipping_total`. Shipping is shown before delivery discounts. A line edit clears the quote, tax and shipping. The cart recalculates merchandise savings for saved codes and active automatic offers. Otherwise it shows current base prices in its currency. If a base price is missing, the subtotal and total are null.

Checkout copies the delivery destination and saved billing address onto the order. Later edits to customer addresses leave the order unchanged. Partial deliveries update the quantities on each line. The order remains shipped until every line is fully delivered.

Applying an order edit recalculates tax and replaces the stock allocation in the same transaction. Existing discounts stay with eligible original lines up to their revised value. Replacing the shipping option drops its discount. Orders with both merchandise and shipping discounts, active fulfillments or an incompatible stock snapshot reject the edit with HTTP 409.

## Example boundaries

The example uses public fixture identities and bounded UTF-8 uploads. Carrier-calculated prices need a separate integration. See [Stripe test authorization](payments/README.md) for the supported payment flow. The original database and regression suites remain available through `legacy verify`.
