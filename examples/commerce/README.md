# Blood commerce example

The [native commerce example](native/README.md) runs on Bloodline, Critical, Borm and PostgreSQL. It writes directly to the [Medusa 2.25.6 public schema](prototype/medusa/README.md). The default profile serves 61 storefront operations, 451 admin operations and the signed upload endpoint. The [background worker](native/worker/) runs alongside the server and processes order and inventory events.

See [Configure checkout](native/README.md#configure-checkout) for regional prices, flat-rate delivery and promotion stacking.

## Run the storefront

The runner stages Bloodline and Critical locally and fetches the pinned Borm revision from GitHub with the committed dependency lock. The example entry points use `tls.Disabled` and `crypto.Unaudited` for local PostgreSQL and loopback provider fixtures. Configure vetted service providers before connecting to production databases or HTTPS services.

Use a non-root account with Git, Blood 0.0.28, PostgreSQL 18 or 19 client and server tools with `pg_trgm` and `unaccent`, curl and OpenSSL. Set `PG_BIN` if `pg_config --bindir` does not select the desired PostgreSQL installation. Run one command at a time from the repository root.

```sh
sh examples/commerce/run.sh serve
sh examples/commerce/run.sh verify
sh examples/commerce/run.sh models
sh examples/commerce/run.sh metrics
sh examples/commerce/run.sh openapi > /tmp/commerce.json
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

The `metrics` check uses the native application by default. It stages the optional instrumentation extension and verifies that all 513 routes map to the 343 distinct URL patterns. With the instrumentation extension installed, use `app.instruments_capacity(opts)` to check label capacity before building the registry. The default is 64. Use `app.instruments_output_estimate(opts)` for a conservative byte budget across methods and status classes. Keep `app.instruments_output_fits(opts)` as the separate rendering check for the measured workload. One success per registered method and path exceeds the output ceiling with default histograms. For that workload use `MetricsOptions { max_routes: 512, max_output: 262144, expose_histograms: false }`. More status classes or larger counters can increase the required space.

## Staged build

`run.sh` never builds in the source tree. It makes a temporary workspace under `/tmp/commerce.XXXXXXXX`, copies the current `bloodline/`, `package.lock`, `admin/` and `storefront/` into it, writes `workspace.blood` from `workspace.blood.in`, stages the local Critical extension and fetches the pinned Borm revision. Repository edits are picked up by the next command, nothing is written back, and the workspace, cluster and processes are removed on exit. The cluster is created with `initdb -A scram-sha-256` and fresh random passwords, and the runner refuses to start when `SHOP_PORT` already answers HTTP.

Generated and profile-specific sources exist only in the build:

| Staged into the build | Written by |
| --- | --- |
| `MOUNT_ORDER` appended to `admin/operations.blood` | [checks/mount.blood](checks/mount.blood), in `Operation` variant order |
| `admin/storage.blood`, `admin/admin_bridge.blood`, `trade/`, worker, workflow and provider sources | the native profile |
| `TRACE_ROUTES = true` in `admin/server.blood` | the native trial and `verify` |
| `SHOP_PORT` in `storefront/main.blood`, then grep-checked | every profile |
| `storefront/trials/` from `prototype/checks/`, plus `native/http/` and `native/admin/*/` in the native profile | a `trial` run |
| `admin/openapi.blood`, `admin/metrics_tests.blood`, `admin/guard_inventory.blood` | the command that uses them |

[The native installer](native/install.sh) defines schema order for trials and migration. Trials supply the fixture seed before grants. Both paths skip numbered admin directories except p13 inventory and p19 workflow. The legacy profile applies `admin/migrations/*/*.sql` and `storefront/sql/seed.sql`, then `storefront/sql/runtime_grants.sql`.

`preflight`, `boundary`, `compiler`, `openapi`, `metrics` and the `blood` passthrough all stop before `initdb`, so they need no cluster or listener. For a fast loop, run Blood directly in the staged workspace:

```sh
sh examples/commerce/run.sh blood test
sh examples/commerce/run.sh blood test admin/route_contract_tests.blood
```

Arguments after `blood` pass through unchanged, with paths relative to the build root. Staging still runs; the preflight, parity and boundary checks are skipped.

## Add a typed operation

[admin/operations.blood](admin/operations.blood) is the only route table. Declaration order is mount order, so a variant placed in the middle reorders the generated mount and every snapshot below it. Each operation declares its stable ID, method, path, handler, access policy and any body or replay limit in one place, and the mount list is generated rather than hand-written.

1. Add the variant to `pub enum Operation` in mount position.
2. Declare its ID as `pub const NAME: u32 = <id>` in [admin/routes.blood](admin/routes.blood) or `admin/admin/adminroutes.blood`. IDs are persisted, must stay unique, and do not change across releases.
3. Add the `contract` arm. `get` covers plain reads; a probe, refresh or reading POST names its method and `critical.Policy` through `endpoint`, and a write chooses a `critical.ReplayKey` of `.Required` or `.Optional`. [Request decoders](admin/validation.md) parse the payload behind the handler.
4. Select the handler. The [version rule](admin/policy.blood) follows it: checkout, order actions, after-sales and status require `If-Match`, drafts accept it, and the rest ignore it.
5. Raise `max_body` only where the payload needs it. Most operations keep the 2,048-byte default and [route limits](admin/routes.blood) set `WIRE_LIMIT` as the mount-wide ceiling; the existing exceptions are 4,352 bytes for image links, 8,192 for shipping option types, 16,384 for layout and order metadata, and 65,536 for promotion creation, price-list creation and selected batch operations. Price-list updates and product removals take a budget derived from their field and batch sizes instead. JSON artifact uploads allow space for escaped content and metadata over 65,536 decoded bytes, and presigned grants keep 2,048. Set `replay_seconds` when a keyed reply must stay replayable, as cart creation, capture and refund do for 24 hours.
6. Bind storage for the native profile in one of the three forms preflight accepts: an `admin.routes.NAME => .Some("action")` arm in [native/storage.blood](native/storage.blood), a typed plan such as `fulfillment_plan` in that file or in [native/admin_bridge.blood](native/admin_bridge.blood), or a `WHEN <id> THEN result := shop.api_<lowercased name>(...)` arm in [native/sql/91_admin.sql](native/sql/91_admin.sql). The three command-status operations are handled by Critical and need no binding.
7. Update the counts the new route moves: the row and array length in the [inventory snapshot](admin/route_contract_tests.blood), the route and pattern counts in [checks/metrics_tests.blood](checks/metrics_tests.blood), and the dispatcher arm count in [native/checks/routes.sql](native/checks/routes.sql).

## Contract checks

| Command | Asserts |
| --- | --- |
| `run.sh preflight` | parsable, unique IDs for all 513 operations and a native binding for each ([checks/coverage.blood](checks/coverage.blood)) |
| `run.sh boundary` | no direct PostgreSQL query or execution in Admin source outside [the database adapter](admin/db.blood); also the first step of `verify`. See [Critical in Admin](guides/CRITICAL.md) for the division of responsibilities and the live transaction checks |
| `run.sh blood test admin/route_contract_tests.blood` | the 513 inventory rows in mount order with guard, operation ID and body cap, and that version and replay rules still follow the mounted command |
| `run.sh openapi > /tmp/commerce.json` | prints OpenAPI 3.1 from the same mount; `verify` additionally tests that the export keeps mounted verbs, body caps and Critical headers together ([checks/openapi.blood](checks/openapi.blood)) |
| `run.sh compiler` | valid and invalid consumers of the operation contracts in a temporary workspace: each family starts from a control that must check clean, then restores the source after judging the rejection ([checks/compiler.blood](checks/compiler.blood)) |
| `run.sh metrics` | 513 routes over 343 distinct patterns, plus the label and output budgets |
| `run.sh verify` | boundary, preflight and parity up front, then the OpenAPI test, the compiler check, the trial suites and the route log below |

`verify` is the end-to-end contract. The staged trial server writes `ROUTE <id> <status>` for every handled request, and coverage then requires a 2xx and a rejection for each of the 513 operations: 403 for 512 of them and 400 for the signed upload endpoint. The rejection half needs no per-operation test because [native/http/guards.blood](native/http/guards.blood) sweeps the mounted inventory, substituting a fixture value for each path parameter and sending staff routes as a shopper and storefront routes as an unknown identity. You write the 2xx case.

## Replay tests

The trial reads the mounted write policies and repeats every successful required-key write through the HTTP client. Each retry must carry `Idempotent-Replayed: true`. An unknown actor must receive 403. For writes that accept a body, changing the payload under the same key must return 409. Status probes read a decision and are excluded from the write count.

Edit [the shared receipt table](schema/critical_replay.sql) once and run `blood run schema/critical_replay.blood -- --write` from this directory. Preflight checks both generated profiles for drift. The default SQL loaders keep the inventory and workflow phase directories that supply live functions. Other numbered phase directories remain available for reference.


A keyed write files its receipt in `critical.commands` under tenant, subject, operation and `Idempotency-Key`. A matching retry answers `{"decision":"replayed"}` with `Idempotent-Replayed: true` instead of running the command again. The other labels are `applied`, `confirmed`, `denied`, `conflict`, `stale`, `rate_limited`, `outcome_unknown`, `unavailable` and `internal`. When the operation sets `replay_seconds`, send one `Prefer: return=representation` header on both attempts to get the recorded body back; a stored reply also sets the legacy `Idempotent-Replay: true`. Missing or expired snapshots fall back to the decision. See [Transactions and database maintenance](guides/OPERATIONS.md).

Check it against `serve`. Both replies name the same cart, and only the second carries the marker.

```sh
key=$(openssl rand -hex 8)
curl -is -X POST -H 'Authorization: Bearer alice' -H "Idempotency-Key: $key" \
  -H 'Prefer: return=representation' http://127.0.0.1:18660/store/carts
curl -is -X POST -H 'Authorization: Bearer alice' -H "Idempotency-Key: $key" \
  -H 'Prefer: return=representation' http://127.0.0.1:18660/store/carts
```

In the suites you do not send the second request. `call_with` in [storefront/verify.blood](storefront/verify.blood) resends every keyed non-`GET` 200 and fails on an unmarked retry, so a new keyed write is covered by its own scenario call. Use `expect_replayed(doc, what)` for the marker and `expect_replayed_only(doc, what)` to require the decision member alone, which is what shows the command did not run twice. A keyed retry keeps its receipt and receives a new `X-Request-Id`.

`verify` also crashes the stack. [native/workflow/restart.sh](native/workflow/restart.sh) snapshots [native/workflow/recovery.sql](native/workflow/recovery.sql), sends `SIGKILL` to the server, stops PostgreSQL in immediate mode with a shipment written but uncommitted, restarts both and compares the snapshots, then replays `place-tea`, `trial-capture`, `trial-refund`, `trial-ship` and `trial-deliver` under their original keys through `storefront.restart.main` and compares again. Add cases to [native/workflow/restart.blood](native/workflow/restart.blood) instead of a new runner step. In the staged build the server also prints `REPLAY <id>` for each replayed write. Worker redelivery is separate: the native trial runs the worker through `publish` and `recover` with [native/worker/checks/](native/worker/checks/) expiring a lease in between, and [durable order recovery](native/workflow/README.md) covers the operator path.

## Legacy comparison profile

The remaining admin and worker examples describe the original `market` implementation. Select it explicitly to reproduce the original regression suite. The [upstream API comparison](upstream/README.md) also uses this implementation. Use `legacy metrics` to check the original registry.

```sh
sh examples/commerce/run.sh legacy serve
sh examples/commerce/run.sh legacy verify
sh examples/commerce/run.sh legacy metrics
```

The runner supplies the [startup settings](storefront/settings.blood). The server and benchmark read `MARKET_URL`, qualification reads `MARKET_CHECK_URL`, and the worker reads `MARKET_WORKER_URL`. Each requires a PostgreSQL URL with a host. The worker validates `MARKET_WORKER_PHASE` as `publish` or `recover` before connecting. The verifier accepts `base` (the default) or `extensions` for `MARKET_VERIFY_PHASE`.

`GET /admin/uploads` and `GET /admin/events/queue` accept `limit` from 0 to 100 and `offset` from 0 to 1,000,000. Both default to the first 100 records. A zero limit returns the count without records.

The verification database counts statement-level inserts into option definitions, values and links. Both the one-option and 16-option cases must insert the expected rows in one operation per table. This measures committed writes, excluding reads and transaction control.

## Where to look

| Path | Purpose |
|---|---|
| [native/](native/) | Native persistence, admin workflows, HTTP checks and notification worker |
| [admin/](admin/) | Shared route and policy definitions, transaction coordinator and legacy adapters |
| [checks/](checks/) | Staged-build mount list, coverage, boundary, compiler, OpenAPI and metrics checks |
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
