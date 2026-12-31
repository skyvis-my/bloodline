[![Bloodline — Native HTTP APIs for Blood](guides/assets/bloodline.svg)](https://skyvis-my.github.io/bloodline/)

**Bloodline puts access rules next to the routes they protect.** Build native HTTP APIs with Blood’s first-party server. Keep the request type, verifier, validation and handler in one feature. If you wire a member-only handler to a public route, the compiler catches it.

**192,396 JSON requests/s** · **2.5 MiB RSS** · **6 ms median first response** in our [five-round loopback benchmark](#performance).

Experimental 0.5.0 development build · [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28) · [MIT](LICENSE) · [CI status](https://github.com/skyvis-my/bloodline/actions/workflows/verify.yml)

- [Run your first API](#run-your-first-api)
- [Build or deploy an API](guides/README.md)
- [Find code and contribution checks](#find-code-by-task)
- [Read the benchmark results](#performance)
- [Build a cursor-first list](extensions/borm/WORKLOADS.md#page-through-a-tenants-records)
- [Check performance budgets](bench/PERF_CLI.md)

## One route, one access policy

A project preview should only accept a small draft from someone who owns the project. Here’s the registration from the [starter](tools/skills/bloodline/assets/starter/api/projects.blood).

```blood
bloodline.guard("/projects", guard)
    .post("/{id}/preview")
    .require(owns_project)
    .limit_body(4096)
    .handle(preview)
```

![For a valid project ID within the body limit, identity or ownership denial returns 403, invalid JSON returns 422, and a valid draft returns 200.](guides/assets/project-route.svg)

The guard supplies a typed `Member`. The ownership check runs before the handler decodes the draft. Requests over 4 KiB can be rejected with 413 before authentication. The [starter denies access](tools/skills/bloodline/assets/starter/api/main.blood) until you connect your own verifier.

## Handle a retried command

The [business API example](guides/BUSINESS.md) checks ownership before replaying a saved reply. A fresh update must match the resource revision. The example uses a bounded in-memory store that resets on restart.

```blood
let note = bloodline.Shape.new().text("note", 1, 128)
let routes = deals.commands("/{id}").require(owns)
    .revise("approve", move note, can_approve, approve).finish()
    .alias("/api", "/v1")
```

[Run the example](examples/sample/features/business.blood) · [Generate a vertical slice](guides/BUSINESS.md#generate-a-vertical-slice) · [See the concurrency tests](tests/integration/business.blood)

## Run your first API

See the [development guide](guides/DEVELOPMENT.md) to generate a protected feature, export OpenAPI and review access policies.

Install [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28) with its matching standard library and Clang 16 or newer.

**The CLI, starter and server use Blood.** The launcher uses a POSIX shell. The optional OTLP forwarder uses curl for transport. Blood also builds the documentation site.

Already using Blood? Run `blood toolchain install 0.0.28` to install the pinned version alongside your current one. The workspace selects it automatically.

```sh
git clone https://github.com/skyvis-my/bloodline.git
cd bloodline
blood --version
blood pkg fetch
blood run sample.main
```

In another terminal, try a public user lookup and a protected order.

```sh
curl -i http://127.0.0.1:18481/users/42
curl -i http://127.0.0.1:18481/orders/42
```

Expect HTTP 200 for the public lookup and HTTP 403 for the protected order.

Ready to build your own? Generate a standalone workspace with a health check, protected project preview and tests. Run these commands from the repository root.

```sh
cli="$PWD/bloodline-cli"
"$cli" doctor
"$cli" new ../my-api --starter rest
cd ../my-api
blood test
blood run api.main
```

Check `curl http://127.0.0.1:18486/health` for `ready`. Set `HP_PORT` to override the default port. Generated apps validate [startup settings](guides/site/guides/configuration.md) before listening. The generator copies a snapshot of Bloodline into a new directory. See the [starter reference](guides/site/guides/contracts.md) for the minimal, Borm and Critical options. [Follow the quickstart →](https://skyvis-my.github.io/bloodline/start.html)

## Add a guarded feature

Stop the server and run these commands from the generated REST workspace. Use the same shell so `$cli` still points to the checkout.

```sh
"$cli" add slice finance/invoices
"$cli" add command finance/invoices approve
"$cli" test finance/invoices
"$cli" verify finance/invoices
"$cli" routes
```

Look for `POST /projects/finance/invoices/{id}/approve`. Edit `approve` in `api/finance_invoices_rules.blood`. The [typed operation](guides/BUSINESS.md#generate-a-vertical-slice) owns authorization, validation and the decision. HTTP and workers call it directly. The running starter denies access until you supply a verifier.

To persist the decision in PostgreSQL, run `"$cli" extensions enable borm`, then `"$cli" add entity invoices amount:i64`. Bind the generated model to verified context and call `repo.execute` in the rules. The [stateful operation guide](extensions/operations/README.md#make-a-decision-stateful) covers permissions, migrations, replay and recovery.

See the [framework source map](bloodline/README.md) for routing, authentication, validation, HTTP, runtime and observability code. They share one `bloodline` package.

## Optional extensions

HTTP validators, conditional responses, content negotiation and sensitive values ship in core. Automatic response caching, Redis, image inspection, file storage, job queues and authentication workflows are optional. Add individual extensions with `--with` and related capabilities with `--pack`. See the [extension catalog and installation guide](extensions/README.md).

```sh
./bloodline-cli new ../release-api --starter rest --with auth --pack uploads
```

See the [auth setup guide](extensions/auth/README.md) for email codes, verification with an existing session store, PostgreSQL migrations and the [Better Auth comparison](bench/auth/README.md).

## Build beyond the first route

| What you need | How Bloodline handles it |
| --- | --- |
| [Service lifecycle](guides/DEVELOPMENT.md#running-a-managed-service) | Check exposure before binding, set route deadlines and drain connections on SIGTERM. |
| [Inspect a request](guides/DEVELOPMENT.md#reviewing-a-change) | Resolve a path to its owner, guard, hooks, declared limits and contract offline. |
| [Nested routes](guides/FILES.md#compose-a-feature) | Mount features under a prefix. Child routes inherit outer checks and can tighten body limits. |
| [Middleware per route](guides/MIDDLEWARE.md) | Chain checks in order and run response hooks on success or denial. |
| [Validated JSON](examples/sample/features/users.blood) | Decode a typed draft, apply domain rules and map failures to consistent JSON errors. |
| [Uploads](guides/FILES.md#buffered-forms) | Bound file count, size and image dimensions. A separate experimental, single-client listener supports streaming to private storage. |
| [Browser sessions](guides/FILES.md#cookies-sessions-and-csrf) | Opt in to signed, host-only cookies and enforce origin and CSRF checks on unsafe requests. |
| [Logs and traces](SECURITY.md#access-logs-and-traces) | Correlate structured access logs with request IDs and enable sampled OpenTelemetry spans. |

See the [security regression report](https://github.com/skyvis-my/bloodline/blob/main/tests/security/README.md) for the OWASP coverage map, ten-framework comparison and raw test results.

**Security defaults.** Each feature starts with a 64 KiB body limit. Bloodline adds `nosniff` to application responses and `no-store` to protected responses and errors. Your application supplies identity and authorization. See [security boundaries](SECURITY.md) for transport limits and operational requirements.

## Performance

The [application benchmark](bench/http/893035e/RESULTS.md) covers four request types, 10 to 10,000 static routes and optional instrumentation. The [concurrency test](bench/http/893035e/scale.md) varies connections from 1 to 256. The [payload test](bench/http/893035e/payload.md) measures 1 KiB and 64 KiB responses. [Dispatch microbenchmarks](bench/http/893035e/micro.md) isolate routing, guard checks, response policy and HTTP serialization.

[Managed API latency](#managed-api-latency) · [.NET 11 Minimal API comparison](#bloodline-vs-net-11-minimal-api)

On 31 December 2026, Bloodline served **192,396 JSON requests/s** and **195,826 plaintext requests/s**. Blust led the JSON comparison at 195,010 requests/s. Their [five-round ranges](bench/comparison/RESULTS.md) overlapped on this shared Apple M4 Pro.

[![Median JSON requests per second on an M4 Pro. Blust 195,010, Bloodline 192,396, Axum 168,603, Gin 126,286, Fastify 108,560, Hono 107,299, Express 77,765.](guides/assets/json-throughput.svg)](bench/comparison/README.md)

Each ratio divides the framework’s throughput by Bloodline’s throughput (1.00×). The public `GET /users/42` route parses an ID and serializes a small record. Bloodline’s median JSON p99 was **0.64 ms**. Memory is process RSS after JSON load. The run used Blood 0.0.28 and 64 keep-alive connections on an Apple M4 Pro, without authentication, TLS or a database. See the trial ranges before interpreting small differences.

[Full comparison](bench/comparison/README.md) · [Raw runs](bench/comparison/runs.tsv) · [Integrated results](bench/next/RESULTS.md) · [Guarded routes](bench/next/workloads/guarded.md) · [Middleware chains](bench/next/workloads/chains.md) · [Uploads and cookies](bench/next/workloads/uploads.md)

### Managed API latency

In a separate 28 December 2026 experiment, we measured how tracking waiting requests lets Bloodline skip scanning an empty queue. With **4,096 queue slots configured and none occupied**, p99 latency fell and throughput rose in all eight pairs. With the default queue disabled, performance was essentially unchanged.

| Managed GET / | Default | 4,096 empty slots |
|---|---:|---:|
| p99 latency | +0.21% | −27.13% |
| Throughput | −0.02% | +23.33% |
| CPU time per request | +0.17% | −24.91% |

Each change is the median of eight paired runs on a shared Apple M4 Pro with 16 keep-alive connections per build. Both configurations kept adaptive limits and telemetry enabled. Across **9,922,244 requests**, there were no unexpected HTTP statuses or transport errors. The test did not measure a full queue.

[Method, absolute values and raw trials](bench/managed/README.md) · [Website results](https://skyvis-my.github.io/bloodline/#managed-api)

### Bloodline vs .NET 11 Minimal API

In the 28 December 2026 comparison, Bloodline led the short JSON test on throughput. .NET JIT had the lowest p99 latency. The HTTP benchmark used Bloodline revision 842b244.

| GET /users/42 | Bloodline | .NET JIT | .NET Native AOT |
|---|---:|---:|---:|
| Requests/s | 163,048 | 66,801 | 66,805 |
| p99 latency (ms) | 11.660 | 9.210 | 14.770 |
| CPU seconds per million requests | 5.73 | 58.82 | 49.70 |
| First response (ms) | 8.3 | 115.4 | 46.7 |
| RSS after load (MiB) | 2.39 | 95.83 | 25.59 |

Three-run medians on a shared Apple M4 Pro. Other builds and tests ran concurrently. Bloodline ranged from 63,552 to 167,788 requests/s. In one separate 60-second JSON run, Bloodline served 240,903 requests/s, 1.57× Native AOT and 1.67× JIT.

The [full report](bench/net11-matrix/native/RESULTS.md) covers 87 measurements, including guarded routes, SQLite transactions, large responses and socket errors during connection bursts. [Interactive comparison](https://skyvis-my.github.io/bloodline/net11-chart.html) · [Method and raw data](bench/net11-matrix/README.md)

## Find code by task

| I want to… | Start here |
| --- | --- |
| See a request from registration to handler | [Sample application](examples/sample/main.blood), [its tests](examples/sample/tests.blood) and [all examples](examples/README.md) |
| Change the HTTP framework | [Source map](bloodline/README.md) and [public API](bloodline/main.blood) |
| Generate an app or change a CLI command | [CLI dispatch](tools/cli.blood) and [generators](tools/skills/bloodline/scripts/) |
| Add an optional feature or database | [Extensions](extensions/README.md) and [Borm integration](extensions/borm/README.md) |
| Work on Commerce | [Admin](examples/commerce/README.md) owns commerce logic. [Storefront](examples/commerce/storefront/main.blood) runs it. The [Critical checkout fixture](extensions/borm/commerce/README.md) tests a separate database workflow. |
| Reproduce a performance result | [Benchmark instructions](bench/README.md) and [plain HTTP baseline](examples/plain/main.blood) |
| Edit documentation | [Guides](guides/README.md) and [site sources](guides/site/README.md). The build publishes HTML into `docs/`. |
| Verify a change | [Contributing](CONTRIBUTING.md) and [checks by subsystem](AGENTS.md) |

[Admin commerce example](examples/commerce/README.md) · [Headless storefront](examples/commerce/storefront/checkout.http) · [Medusa Store API comparison](examples/commerce/guides/BENCHMARK.md)

## Developer guide

[Website docs](https://skyvis-my.github.io/bloodline/start.html) · [Application wiring](examples/sample/main.blood) · [OpenAPI example](bench/dx/features/bloodline.blood) · [Contract tests](bench/dx/features/CONTRACTS.md)

<details>
<summary><strong>Develop with the Bloodline skill</strong></summary>

The [Bloodline skill](tools/skills/bloodline/SKILL.md) includes tested application templates, feature composition, service wiring, telemetry and verification guidance for this checkout. To install it in Codex from the repository root, link it once into an unused skill path.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
ln -s "$PWD/tools/skills/bloodline" "${CODEX_HOME:-$HOME/.codex}/skills/"
```

In a new session try `$bloodline add a guarded project endpoint and test resource isolation`. The separate Blood language skill is useful for compiler diagnostics.

</details>

<details>
<summary><strong>Try the sample endpoints</strong></summary>

With the sample running, try these requests in a second terminal.

```sh
curl -i http://127.0.0.1:18481/
curl -i http://127.0.0.1:18481/users/42
curl -i -H 'Content-Type: application/json' -d '{"name":"Ada","age":36}' http://127.0.0.1:18481/users
curl -i http://127.0.0.1:18481/orders/42
curl -i -H 'x-demo-role: member' http://127.0.0.1:18481/orders/42
```

Expect `hello`, a user, a 201 echo and two 403 denials. A caller cannot acquire a member identity by setting the demo header on the default sample. The last two responses carry `Cache-Control: no-store`. Data is synthetic and nothing is persisted. Stop with Ctrl-C. Bun is needed only for the [benchmark](bench/reports/REPORT.md).

</details>

<details>
<summary><strong>Add a route to the sample</strong></summary>

A public group supplies `bloodline.Public`. In [examples/sample/main.blood](examples/sample/main.blood), add this function and register it with `home.add(.Get, "/health", health)` before mounting the group.

```blood
priv fn health(req: http.Request, ctx: bloodline.Public) -> Result<http.Response, bloodline.Fault> {
    .Ok(http.Response.ok("ready"))
}
```

For a protected feature, the guard supplies the context type for every route. The [orders slice](examples/sample/features/orders.blood) keeps the member type, guard and handler together. Replace its deny function with your own verified identity and authorization decision.

```blood
pub fn routes() -> bloodline.Feature<Member> {
    let orders = bloodline.guarded<Member>("orders", "/orders", deny)
    orders.add(.Get, "/{id}", read)
    move orders
}
```

A handler requiring `Member` cannot register on a public group. `sh tests/verify.sh` checks this with a deliberately invalid program. Run `blood run sample.inventory.main` to see every registered method, path, owner, guard policy and hook count. The [snapshot](tests/routes.txt) catches accidental changes.

</details>

<details>
<summary><strong>Install in an existing workspace and migrate from v0.1.0</strong></summary>

Copy `bloodline/` into your workspace, add it to `members`, and merge the grants from [workspace.blood](workspace.blood). Add both dependencies from [examples/sample/package.blood](examples/sample/package.blood) to your program's manifest. Keep your program's own name and entry point. Run `blood pkg lock` then `blood test`.

For a single public feature, use `bloodline.single(move feature)` and the built-in `bloodline.Serve` layer as in [the payload fixture](examples/sample/payload.blood). For up to four independent contexts, use [typed composition](bloodline/routing/chains/compose.blood) and follow the [sample HTTP layer](examples/sample/main.blood). For manual dispatch keep each mount paired with the app that created it. A scope's prefix and route suffix concatenate literally.

### Migrating from v0.1.0

- Replace per-route `Scope` values with `public_group` or `guarded` and register callbacks on the returned feature. The shared actor string is gone. Guard contexts must be cloneable.
- Replace positional `number(req, 0)` with `number(req, "id")`. Use `param` for raw UTF-8 strings. These helpers scan ordinary `{name}` captures in the matched pattern. Missing values, invalid unsigned integers and overflow map to 422.
- Replace `body<Draft>` with `json<Draft>(req, validate)`. The [users slice](examples/sample/features/users.blood) accepts application/json with optional parameters and checks domain rules after decoding. The default derived decoder ignores extra keys. Only declared fields are echoed.
- Replace `bloodline.Live` with `Serve` or your application's layer. Provide a `Backend` implementation or `bloodline.Unconfigured` when no service routes are used.

</details>

<details>
<summary><strong>Request lifecycle and error mapping</strong></summary>

1. Blood's first-party router compiles the table before listening. The selected feature's guard runs before the handler. A rejected guard skips all handler work.
2. Use `add` for a callback returning a response, `write` to assign a response directly into the provided mutable slot, or `service_route` to prepare a key for a service. The [repository tests](bloodline/tests.blood) show how one route uses interchangeable stateful and failing layers. The service receives the key and native request. It can declare dependencies through its layer.
3. The [default mapper](bloodline/validation/input.blood) returns a JSON error code. TooLarge maps to 413, Invalid and Field map to 422, Denied to 403, Missing to 404, Method to 405 and Internal to 500. Use `app.map_errors` to expose selected field names. The [custom mapper test](examples/sample/tests.blood) keeps submitted values private. Allow survives 405 mapping.
4. Feature hooks run in registration order on success, handler failure and guard denial. Use `bloodline.header(mut res, name, value)` to replace a header. Unmatched paths and wrong methods have no matched hooks. Transport errors and process traps are outside this lifecycle.

Callbacks are synchronous and noncapturing. Responses are buffered. The ordinary return path clones the response for ownership. For larger payloads the [write example](examples/sample/payload.blood) avoids that copy. Run `blood map --sig 'bloodline.*'` for signatures.

</details>

See [earlier benchmarks and developer experience reports](bench/reports/README.md) for historical comparisons.

## Contribute

Run `sh tests/verify.sh` to check the library, starter, route inventory and live HTTP behavior. The [contribution guide](CONTRIBUTING.md) explains how to add a feature and test accepted and rejected requests.

Bloodline is [MIT licensed](LICENSE). Dependencies retain their own licenses.
