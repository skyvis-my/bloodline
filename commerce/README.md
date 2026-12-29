# Market

Market is an experimental headless commerce framework for Blood 0.0.25 and PostgreSQL. It takes inspiration from Medusa’s separation of commerce modules, storefront routes, admin operations and checkout workflows. The [market package](market/package.blood) owns the HTTP server and transaction boundaries. The [shop application](shop/main.blood) supplies identity, price rules, delivery and payment policy. The package has no dependency on the shop.

## Run the shop

Use a non-root account with Git, Blood 0.0.25, PostgreSQL client and server tools, curl and OpenSSL. Set `PG_BIN` if `pg_config --bindir` does not select the desired PostgreSQL installation. Run one command at a time from the repository root.

```sh
sh commerce/run.sh serve
sh commerce/run.sh verify
sh commerce/run.sh compare
```

The runner builds a release executable, initializes a disposable PostgreSQL cluster on 18661 and listens on 127.0.0.1:18660. It removes the database when it exits. Serve keeps running until Ctrl-C. Verify runs the [Blood integration client](shop/verify.blood) and [database assertions](shop/evidence.sql). Compare requires Node 22, npm and port 18529 for the full Medusa server. See the [benchmark](BENCHMARK.md).

With serve running, open [checkout.http](shop/checkout.http) or start with these requests.

```sh
curl -H 'Authorization: Bearer alice' http://127.0.0.1:18660/store/products
curl -X POST -H 'Authorization: Bearer alice' http://127.0.0.1:18660/store/carts
```

The fixture maps Alice and Bob to distinct shoppers, `admin` to staff, and `other` and `second-admin` to a separate tenant. All five bearer tokens are public test data. Replace the [fixture identity mapping](shop/auth.blood) before handling real data.

## Build another application

Copy this workspace, keep `critical`, `market` and `borm`, and replace the `shop` member with your own package. Use the existing [manifest](shop/package.blood) and [workspace grants](workspace.blood) as a starting point. Apply all [SQL migrations](sql/) in filename order once in a fresh database under the schema owner. Use a separate runtime role with the grants in [run.sh](run.sh). Set `MARKET_URL` to its PostgreSQL URL.

1. Construct [market.Store](market/config.blood). The identity hook accepts the single Authorization value and returns an optional tenant, subject and admin role. Missing or invalid claims fail closed.
2. Supply a discount callback in integer minor units. Return `.None` to reject a coupon and `.Some(0)` for no discount. Configure a country, currency, shipping rate and tax basis points. A zero free-shipping threshold disables the waiver.
3. Supply a payment decision function. The callback reads the scoped cart ID, version, total and currency. Pending and authorized decisions permit the order. Declined rolls back inventory and receipt reservation. These hooks are pure. A real payment integration needs a separate settlement and reconciliation workflow.
4. Implement `market.Factory.settings` to return a consistent store on each worker. Use `market.serve` for two loopback workers or provide the `market.Api(pool, store)` HTTP layer with a host-owned `sql.pg.Pool` in a host you own. [shop/main.blood](shop/main.blood) shows the default setup. [shop/benchmark.blood](shop/benchmark.blood) shows a second configuration without framework edits.

```sh
cd commerce
blood pkg fetch
blood test
blood check
blood lint
blood build shop.main --release -o /tmp/market-shop
```

## API

See [all registered routes](market/routes.blood) and the [Medusa comparison](COVERAGE.md). The table below covers the original checkout flow. The expanded ten-request flow is exercised in the [comparison client](../high_pressure/commerce/medusa.mjs).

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
| POST /admin/products | Create `{"id":"mint","title":"Mint","unit_price":250,"stock":2}` |
| POST /admin/products/{id}/stock | Replenish with `{"quantity":3}`. Each submission increments stock |
| POST /admin/orders/{id}/fulfillment | Set `{"status":"shipped"}`, then delivered, or cancel a placed order |
| GET /admin/events | Read the latest 100 outbox entries for this tenant |

### Quote and commit

A line edit clears the quote. Quote with `{"email":"alice@example.test","address":"1 Main St","country":"us","coupon":"SAVE10"}`. Use an empty coupon string for regular pricing. Two teas cost 2,400 cents. The example deducts 240, computes 108 tax on the discounted goods and adds 300 delivery, for a total of 2,568 cents. The promotion caps savings at 500 cents and preserves a minimum payable goods value of 1,000 cents. Standard shipping is free from 3,000 discounted cents.

Send a unique `Idempotency-Key` and strong quoted `If-Match` using the returned quote version. Submission returns applied or replayed. After a lost response, use the same key and original version on the status endpoint. Confirmed means the transaction committed. An absent receipt can still be in flight. Retry the same intent with unchanged headers. A different cart or version under an existing key conflicts.

Invalid input returns 400, denial 403, a missing or out-of-scope record 404, stock or transition conflicts 409, a stale or unquoted checkout 412 and a database failure 503. Clients should reconcile uncertain writes. A commit failure returns 503 with outcome_unknown. Keep the original key and reconcile before generating another one.

### Persistence and route policy

[Route policies](market/policy.blood) classify all 295 registered routes before the database lease is acquired. Missing policies fail closed. They govern staff access, body and query acceptance, read and write modes, probes and key requirements. The pool waits up to 250 ms for a lease. Critical sets a two-second lock timeout and a five-second statement timeout within the transaction. These are separate limits, not an end-to-end deadline.

The [Borm snapshot](borm/REVISION) contains the select and mutation builders from the same Bloodflow revision as the High Pressure starter. [Catalog reads](market/products.blood), [stock updates](market/itemwrite.blood), [audit](market/audit.blood), [outbox](market/events.blood) and unkeyed journal inserts use Critical's Borm adapter. It binds parameters on the same leased PostgreSQL connection used for receipt reservation. Locking, aggregates and workflow-specific SQL still use the native driver. A failed handler rolls back before the pool receives its lease.

### Transaction and scope

The [workflow](market/workflow.blood) reserves a tenant-and-subject-scoped receipt, locks the cart and locks products in ID order. The order, receipt, inventory, cart version, audit and outbox commit together. Cancellation restores inventory once. The event feed exposes committed rows without delivering them. The [Critical package](critical/) comes from the same [core template](../high_pressure/critical/core.in) as the generated command starter. Market uses its [PostgreSQL adapter](../high_pressure/critical/postgres.in) with the application's transaction. The runner checks the generated sources before building. The project-specific Borm coordinator, quota lanes, compatibility checks and delivery worker are separate from this build.

All 145 mutation routes journal successful writes. Checkout, credit grants, refunds, payment capture and claim or exchange transitions require an `Idempotency-Key`. Other mutations accept one for durable replay. Keys contain 1–128 ASCII letters, digits, dots, underscores or hyphens. Search and shipping calculation consume no key.

For non-checkout writes the tenant, subject, HTTP method and key identify the receipt. The path and JSON content must match. New receipts ignore whitespace and object field order, preserve array order and reject duplicate fields. Existing receipts keep bytewise matching. A duplicate returns `{"decision":"replayed"}` without repeating the mutation or returning the original response. Unkeyed writes have no replay protection.

After losing a non-checkout response, send `GET /store/commands/status` with the same authorization and key, plus `Command-Method: POST` or `DELETE` and the original `Command-Path`, for example `/admin/products/mint/stock`. A 200 confirmed response proves a commit for that path and key. The probe does not compare a body. A different path returns 409. A missing receipt returns 503 outcome_unknown because the write may still be running. Keep the key and check again. Admin paths require admin access. Checkout uses its own versioned status endpoint.

Claims and exchanges start at version 1 in draft. Use `POST /admin/claims/{id}/request` to submit, `DELETE /admin/claims/{id}/request` to withdraw a draft, and `POST /admin/claims/{id}/cancel` to cancel a submitted request. The same suffixes work under `/admin/exchanges/{id}`. Send an empty body, a new key per action and a quoted `If-Match` version. Reuse that version for status probes and retries. A stale version returns 412 and an invalid transition returns 409. These actions update the request record and do not settle a refund or dispatch a replacement.

Apply migrations [50](sql/50_command_evidence.sql) through [54](sql/54_after_sales.sql) in order when upgrading from migration 49. Grant the runtime role access to the new tables and read access to the audit trail as shown in [run.sh](run.sh). Each new keyed command inserts one linked journal row in the same transaction. Historical journal rows remain unlinked. Clients upgrading from the previous version should add keys to financial writes and handle 503 for absent checkout receipts.

Regenerate the shared sources from the repository root after editing the templates.

```sh
blood run high_pressure/render_critical.blood -- high_pressure commerce core
sed 's/namespace hp/namespace critical/' high_pressure/hp/key.blood >commerce/critical/key.blood
```

The first release uses one region, currency and delivery rate per configured application, one stock count per product, a shared two-connection PostgreSQL pool and a single admin role. It omits real settlement, refund execution, external fulfillment, event dispatch, production identity, migrations for existing databases and multi-region pricing.
