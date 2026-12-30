# Blood commerce example

The [native commerce example](native/README.md) runs on Bloodline, Critical, Borm and PostgreSQL. It writes directly to the [Medusa 2.25.6 public schema](prototype/medusa/README.md). The default profile serves 61 storefront operations, 450 admin operations and the signed upload endpoint. The [background worker](native/worker/) runs alongside the server and processes order and inventory events.

See [Configure checkout](native/README.md#configure-checkout) for regional prices, flat-rate delivery and promotion stacking.

## Run the storefront

The runner stages Bloodline and Critical locally and fetches the pinned Borm revision from GitHub with the committed dependency lock. The example entry points use `tls.Disabled` and `crypto.Unaudited` for local PostgreSQL and loopback provider fixtures. Configure vetted service providers before connecting to production databases or HTTPS services.

Use a non-root account with Git, Blood 0.0.27, PostgreSQL 18 or 19 client and server tools with `pg_trgm` and `unaccent`, curl and OpenSSL. Set `PG_BIN` if `pg_config --bindir` does not select the desired PostgreSQL installation. Run one command at a time from the repository root.

```sh
sh examples/commerce/run.sh serve
sh examples/commerce/run.sh verify
sh examples/commerce/run.sh models
sh examples/commerce/run.sh migration
sh examples/commerce/run.sh blood test
```

The runner builds a release executable, initializes a disposable PostgreSQL cluster on 18661 and listens on 127.0.0.1:18660. `PGPORT` moves the cluster and `SHOP_PORT` moves the listener. Both must be decimal ports from 1 to 65535, and the runner rejects other values before it creates anything. `SHOP_PORT` is compiled into the staged storefront, so the server, the integration client and the benchmark agree on one listener. It removes the database when it exits. Serve keeps running until Ctrl-C. Verify runs the [storefront](native/http/) and [admin](native/admin/) HTTP suites, checks [route coverage](checks/coverage.blood), inspects [database effects](native/checks/) and exercises [worker recovery](native/worker/checks/). Models adds an independent migration and service comparison using Node 22 or 24 and npm. The [migration rehearsal](native/migration/README.md) tests a legacy import in disposable databases. None of these commands migrates an existing application database.

With serve running, open [checkout.http](storefront/checkout.http) or start with these requests. Both use the default listener, so update them when you set `SHOP_PORT`.

```sh
curl -H 'Authorization: Bearer alice' http://127.0.0.1:18660/store/products
curl -X POST -H 'Authorization: Bearer alice' http://127.0.0.1:18660/store/carts
```

The fixture maps Alice and Bob to distinct shoppers, `admin` to staff, and `other` and `second-admin` to a separate tenant. The registration fixture uses `newbie` and the staff tests also use `colleague`. All bearer tokens are public test data. Replace the [fixture identity mapping](storefront/auth.blood) before handling real data.

The following requests exercise the local worker. The first adds three units once per command key. After the worker commits the notification, the second lists the delivered event.

```sh
curl -H 'Authorization: Bearer admin' -H 'Idempotency-Key: receive-demo-1' \
  -H 'Content-Type: application/json' -d '{"quantity":3}' \
  http://127.0.0.1:18660/admin/products/tea/stock
curl -H 'Authorization: Bearer admin' http://127.0.0.1:18660/admin/events/delivered
```

Delivery in this feed means a durable local handoff. By default the worker sends no external requests. The [provider guide](native/providers/README.md) describes opt-in Resend order email, [Stripe test authorization, capture and refund](native/payments/README.md), inventory webhooks and generic HTTP adapters. Verification uses a loopback receiver with synthetic credentials.

## Legacy comparison profile

The remaining admin and worker examples describe the original `market` implementation. Select it explicitly to reproduce the original regression suite. The standalone metrics and [upstream API comparison](upstream/README.md) commands also use this implementation.

```sh
sh examples/commerce/run.sh legacy serve
sh examples/commerce/run.sh legacy verify
sh examples/commerce/run.sh boundary
sh examples/commerce/run.sh metrics
```

The runner supplies the [startup settings](storefront/settings.blood). The server and benchmark read `MARKET_URL`, qualification reads `MARKET_CHECK_URL`, and the worker reads `MARKET_WORKER_URL`. Each requires a PostgreSQL URL with a host. The worker validates `MARKET_WORKER_PHASE` as `publish` or `recover` before connecting. The verifier accepts `base` (the default) or `extensions` for `MARKET_VERIFY_PHASE`.

The `boundary` check scans Admin source for direct PostgreSQL query and execution calls outside [the database adapter](admin/db.blood). It also runs at the start of `verify`. See [Critical in Admin](guides/CRITICAL.md) for the division of responsibilities and the live transaction checks.

The `metrics` check stages the optional instrumentation extension and verifies that all 512 routes map to the 342 distinct URL patterns. With the instrumentation extension installed, use `app.instruments_capacity(opts)` to check label capacity before building the registry. The default is 64. Use `app.instruments_output_estimate(opts)` for a conservative byte budget across methods and status classes. Keep `app.instruments_output_fits(opts)` as the separate rendering check for the measured workload. One success per registered method and path exceeds the output ceiling with default histograms. For that workload use `MetricsOptions { max_routes: 512, max_output: 262144, expose_histograms: false }`. More status classes or larger counters can increase the required space.

Each [operation](admin/operations.blood) declares the stable ID, HTTP method, path, handler, access policy and any body or replay limits. The handler determines the [version rule](admin/policy.blood). Declare the variant in mount order. The [runner](run.sh) generates the mount list from `Operation` in its temporary build. Bind storage and update the [inventory snapshot](admin/route_contract_tests.blood). Keep stable IDs unchanged across releases.

Run `sh examples/commerce/run.sh preflight` to check IDs and native bindings. Run `sh examples/commerce/run.sh compiler` to exercise valid and invalid consumers in a temporary workspace. The full `verify` run includes both checks, exercises all 512 HTTP operations and restarts the disposable database and server before replaying committed commands. See [request decoders](admin/validation.md) and [durable order recovery](native/workflow/README.md).

`GET /admin/uploads` and `GET /admin/events/queue` accept `limit` from 0 to 100 and `offset` from 0 to 1,000,000. Both default to the first 100 records. A zero limit returns the count without records.

The verification database counts statement-level inserts into option definitions, values and links. Both the one-option and 16-option cases must insert the expected rows in one operation per table. This measures committed writes, excluding reads and transaction control.

Most operations accept up to 2,048 request bytes. [Route limits](admin/routes.blood) reserve 4,352 bytes for image links, 8,192 for shipping option types, 16,384 for layout and order metadata, and 65,536 for promotion creation, price-list creation and selected batch operations. Price-list updates and product removals have separate limits based on their field and batch sizes. JSON artifact uploads allow space for escaped content and metadata while enforcing 65,536 decoded content bytes. Presigned uploads keep the 2,048-byte grant limit.

## Where to look

| Path | Purpose |
|---|---|
| [native/](native/) | Native persistence, admin workflows, HTTP checks and notification worker |
| [admin/](admin/) | Shared route and policy definitions, transaction coordinator and legacy adapters |
| [extensions/critical/runtime/](../../extensions/critical/runtime/) | Shared transaction, receipt, and recovery primitives |
| [storefront/](storefront/) | Runnable host, demo identity, and integration checks |
| [upstream/](upstream/) | Pinned Medusa comparison tests and paired workloads |
| [guides/](guides/) | API, operations, comparison, and benchmark evidence |

- [API and checkout workflows](guides/API.md)
- [Transactions and database maintenance](guides/OPERATIONS.md)
- [Critical command reference](guides/CRITICAL.md)
- [Medusa route coverage](guides/COVERAGE.md) and [capability review](guides/MEDUSA_REVIEW.md)
- [Benchmark commands and raw results](guides/BENCHMARK.md)
- [Build an application with Admin](guides/EMBEDDING.md)
