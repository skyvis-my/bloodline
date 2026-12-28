[![Bloodline — Native HTTP APIs for Blood](assets/bloodline.svg)](https://skyvis-my.github.io/bloodline/)

<p align="center">
  <a href="https://skyvis-my.github.io/bloodline/start.html"><strong>Get started →</strong></a> ·
  <a href="https://skyvis-my.github.io/bloodline/">Website</a> ·
  <a href="https://skyvis-my.github.io/bloodline/routing.html">API guide</a> ·
  <a href="https://skyvis-my.github.io/bloodline/#benchmarks">Interactive benchmarks</a>
</p>

**Bloodline puts access rules next to the routes they protect.** Build native HTTP APIs with Blood’s first-party server. Keep the request type, verifier, validation and handler in one feature. If you wire a member-only handler to a public route, the compiler catches it.
[Two-tier application cache](CACHE.md) · Choose local or Redis L2 with cross-worker invalidation and single-flight loading in Redis mode.

**206,694 JSON requests/s** · **2.4 MiB RSS** · **10 ms to first response** in our [five-round loopback benchmark](#performance).

Experimental 0.3.0 development build · [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25) · [MIT](LICENSE) · [CI status](https://github.com/skyvis-my/bloodline/actions/workflows/verify.yml)

[Run the catalog](OPERATIONS.md) · [Distroless Docker](OPERATIONS.md#distroless-docker-sample) · [Automatic connection limits](OPERATIONS.md#sizing-connections) · [Overload protection](OPERATIONS.md#request-admission) · [Kubernetes](deploy/kubernetes/README.md) · [Search APIs and inspect OpenAPI](https://skyvis-my.github.io/bloodline/explorer.html) · [Deployment and checks](OPERATIONS.md#release-checks)

[Compare Core, Enterprise and Critical and install their Codex skills](https://skyvis-my.github.io/bloodline/levels.html).

## One route, one access policy

A project preview should only accept a small draft from someone who owns the project. Here’s the registration from the [starter](skills/bloodline/assets/starter/api/projects.blood).

```blood
bloodline.guard("/projects", guard)
    .post("/{id}/preview")
    .require(owns_project)
    .limit_body(4096)
    .handle(preview)
```

![For a valid project ID within the body limit, identity or ownership denial returns 403, invalid JSON returns 422, and a valid draft returns 200.](assets/project-route.svg)

The guard supplies a typed `Member`. The ownership check runs before the handler decodes the draft. Requests over 4 KiB can be rejected with 413 before authentication. The [starter denies access](skills/bloodline/assets/starter/api/main.blood) until you connect your own verifier.

## Handle a retried command

The [business API example](BUSINESS.md) checks ownership before replaying a saved reply. A fresh update must match the resource revision. The example uses a bounded in-memory store that resets on restart.

```blood
let note = bloodline.Shape.new().text("note", 1, 128)
let routes = deals.commands("/{id}").require(owns)
    .revise("approve", move note, can_approve, approve).finish()
    .alias("/api", "/v1")
```

[Run the example](sample/business.blood) · [Generate a vertical slice](BUSINESS.md#generate-a-vertical-slice) · [See the concurrency tests](tests/integration/business.blood)

## Run your first API

See the [development guide](DEVELOPMENT.md) to generate a protected feature, export OpenAPI and review access policies.

Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25) with its matching standard library and Clang 16 or newer.

**The CLI, starter and server use Blood.** The launcher uses a POSIX shell. The optional OTLP forwarder uses curl for transport. Building the documentation requires Pandoc 3.

Already using Blood? Run `blood toolchain install 0.0.25` to install the pinned version alongside your current one. The workspace selects it automatically.

```sh
git clone https://github.com/skyvis-my/bloodline.git
cd bloodline
blood --version  # 0.0.25
blood pkg fetch
blood run sample.main
```

In another terminal, try a public user lookup and a protected order.

```sh
curl -i http://127.0.0.1:18481/users/42   # 200 OK
curl -i http://127.0.0.1:18481/orders/42  # 403 Forbidden
```

Ready to build your own? Generate a standalone workspace with a health check, protected project preview and tests. Run these commands from the repository root.

```sh
./bloodline-cli doctor
./bloodline-cli new ../my-api --template rest
cd ../my-api
blood test
blood run api.main
```

Check `curl http://127.0.0.1:18486/health` for `ready`. The generator copies a snapshot of Bloodline into a new directory. See [DX workflows](DX_WORKFLOWS.md) for the minimal and managed templates, contract replay, typed SDKs and the API playground. [Follow the quickstart →](https://skyvis-my.github.io/bloodline/start.html)

## Optional add-ons

Proxy trust, conditional caching, compression, route metrics, sensitive values, weighted quotas, audited receipts and webhooks are **off by default**. Choose modules when creating an app or add them later. [See the dependency table and removal instructions](BUSINESS.md#optional-add-ons).

```sh
./bloodline-cli new ../release-api --with weighted-quota --with sensitive
```

## Build beyond the first route

| What you need | How Bloodline handles it |
| --- | --- |
| [Service lifecycle](DEVELOPMENT.md#running-a-managed-service) | Check exposure before binding, set route deadlines and drain connections on SIGTERM. |
| [Inspect a request](DEVELOPMENT.md#reviewing-a-change) | Resolve a path to its owner, guard, hooks, declared limits and contract offline. |
| [Nested routes](FILES.md#compose-a-feature) | Mount features under a prefix. Child routes inherit outer checks and can tighten body limits. |
| [Middleware per route](MIDDLEWARE.md) | Chain checks in order and run response hooks on success or denial. |
| [Validated JSON](sample/users.blood) | Decode a typed draft, apply domain rules and map failures to consistent JSON errors. |
| [Uploads](FILES.md#buffered-forms) | Bound file count, size and image dimensions. A separate experimental, single-client listener supports streaming to private storage. |
| [Browser sessions](FILES.md#cookies-sessions-and-csrf) | Opt in to signed, host-only cookies and enforce origin and CSRF checks on unsafe requests. |
| [Logs and traces](SECURITY.md#access-logs-and-traces) | Correlate structured access logs with request IDs and enable sampled OpenTelemetry spans. |

See the [security regression report](https://github.com/skyvis-my/bloodline/blob/main/security/README.md) for the OWASP coverage map, ten-framework comparison and raw test results.

**Security defaults.** Each feature starts with a 64 KiB body limit. Bloodline adds `nosniff` to application responses and `no-store` to protected responses and errors. Your application supplies identity and authorization. See [security boundaries](SECURITY.md) for transport limits and operational requirements.

## Performance

[HTTP benchmark results](bench/http/RESULTS.md) cover four request types, 10 to 10,000 static routes and the cost of opt-in instrumentation.

[Managed API latency](#managed-api-latency) · [.NET 11 Minimal API comparison](#bloodline-vs-net-11-minimal-api)

Bloodline served **0.96× Blust**, **1.15× Axum**, **1.80× Fastify** and **2.62× Express** JSON throughput on the same machine.

[![JSON requests per second on an M4 Pro. Blust 214,417, Bloodline 206,694, Axum 179,248, Gin 141,714, Fastify 114,679, Hono 111,379, Express 78,778, FastAPI 24,308.](assets/json-throughput.svg)](bench/comparison/README.md)

The ratio divides Bloodline’s throughput by each framework’s throughput. The public `GET /users/42` route parses an ID and serializes a small record. Bloodline’s median JSON p99 was **0.47 ms**. Memory is process RSS after JSON load. The run used Blood 0.0.25 and 64 keep-alive connections on an Apple M4 Pro, without authentication, TLS or a database. See the trial ranges before interpreting small differences.

[Full comparison](bench/comparison/README.md) · [Raw runs](bench/comparison/runs.tsv) · [Integrated results](bench/next/RESULTS.md) · [Guarded routes](bench/next/guarded.md) · [Middleware chains](bench/next/chains.md) · [Uploads and cookies](bench/next/uploads.md)

### Managed API latency

Bloodline now tracks waiting requests so it can skip scanning an empty queue. With **4,096 queue slots configured and none occupied**, p99 latency fell and throughput rose in all eight pairs. With the default queue disabled, performance was essentially unchanged.

| Managed GET / | Default | 4,096 empty slots |
|---|---:|---:|
| p99 latency | +0.21% | −27.13% |
| Throughput | −0.02% | +23.33% |
| CPU time per request | +0.17% | −24.91% |

Each change is the median of eight paired runs on a shared Apple M4 Pro with 16 keep-alive connections per build. Both configurations kept adaptive limits and telemetry enabled. Across **9,922,244 requests**, there were no unexpected HTTP statuses or transport errors. The test did not measure a full queue.

[Method, absolute values and raw trials](bench/managed/README.md) · [Website results](https://skyvis-my.github.io/bloodline/#managed-api)

### Bloodline vs .NET 11 Minimal API

Bloodline led the short JSON test on throughput. .NET JIT had the lowest p99 latency. The HTTP benchmark used Bloodline revision 842b244.

| GET /users/42 | Bloodline | .NET JIT | .NET Native AOT |
|---|---:|---:|---:|
| Requests/s | 163,048 | 66,801 | 66,805 |
| p99 latency (ms) | 11.660 | 9.210 | 14.770 |
| CPU seconds per million requests | 5.73 | 58.82 | 49.70 |
| First response (ms) | 8.3 | 115.4 | 46.7 |
| RSS after load (MiB) | 2.39 | 95.83 | 25.59 |

Three-run medians on a shared Apple M4 Pro. Other builds and tests ran concurrently. Bloodline ranged from 63,552 to 167,788 requests/s. In one separate 60-second JSON run, Bloodline served 240,903 requests/s, 1.57× Native AOT and 1.67× JIT.

The [full report](bench/net11-matrix/native/RESULTS.md) covers 87 measurements, including guarded routes, SQLite transactions, large responses and socket errors during connection bursts. [Interactive comparison](https://skyvis-my.github.io/bloodline/net11-chart.html) · [Method and raw data](bench/net11-matrix/README.md)

## Developer guide

[Website docs](https://skyvis-my.github.io/bloodline/start.html) · [Application wiring](sample/main.blood) · [OpenAPI example](bench/dx/features/bloodline.blood) · [Contract tests](bench/dx/features/CONTRACTS.md)

<details>
<summary><strong>Develop with the Bloodline skill</strong></summary>

The [Bloodline skill](skills/bloodline/SKILL.md) includes tested application templates, feature composition, service wiring, telemetry and verification guidance for this checkout. To install it in Codex from the repository root, link it once into an unused skill path.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
ln -s "$PWD/skills/bloodline" "${CODEX_HOME:-$HOME/.codex}/skills/"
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

Expect `hello`, a user, a 201 echo and two 403 denials. A caller cannot acquire a member identity by setting the demo header on the default sample. The last two responses carry `Cache-Control: no-store`. Data is synthetic and nothing is persisted. Stop with Ctrl-C. Bun is needed only for the [benchmark](REPORT.md).

</details>

<details>
<summary><strong>Add a route to the sample</strong></summary>

A public group supplies `bloodline.Public`. In [sample/main.blood](sample/main.blood), add this function and register it with `home.add(.Get, "/health", health)` before mounting the group.

```blood
priv fn health(req: http.Request, ctx: bloodline.Public) -> Result<http.Response, bloodline.Fault> {
    .Ok(http.Response.ok("ready"))
}
```

For a protected feature, the guard supplies the context type for every route. The [orders slice](sample/orders.blood) keeps the member type, guard and handler together. Replace its deny function with your own verified identity and authorization decision.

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

Copy `bloodline/` into your workspace, add it to `members`, and merge the grants from [workspace.blood](workspace.blood). Add both dependencies from [sample/package.blood](sample/package.blood) to your program's manifest. Keep your program's own name and entry point. Run `blood pkg lock` then `blood test`.

For a single public feature, use `bloodline.single(move feature)` and the built-in `bloodline.Serve` layer as in [the payload fixture](sample/payload.blood). For up to four independent contexts, use [typed composition](bloodline/compose.blood) and follow the [sample HTTP layer](sample/main.blood). For manual dispatch keep each mount paired with the app that created it. A scope's prefix and route suffix concatenate literally.

### Migrating from v0.1.0

- Replace per-route `Scope` values with `public_group` or `guarded` and register callbacks on the returned feature. The shared actor string is gone. Guard contexts must be cloneable.
- Replace positional `number(req, 0)` with `number(req, "id")`. Use `param` for raw UTF-8 strings. These helpers scan ordinary `{name}` captures in the matched pattern. Missing values, invalid unsigned integers and overflow map to 422.
- Replace `body<Draft>` with `json<Draft>(req, validate)`. The [users slice](sample/users.blood) accepts application/json with optional parameters and checks domain rules after decoding. The default derived decoder ignores extra keys. Only declared fields are echoed.
- Replace `bloodline.Live` with `Serve` or your application's layer. Provide a `Backend` implementation or `bloodline.Unconfigured` when no service routes are used.

</details>

<details>
<summary><strong>Request lifecycle and error mapping</strong></summary>

1. Blood's first-party router compiles the table before listening. The selected feature's guard runs before the handler. A rejected guard skips all handler work.
2. Use `add` for a callback returning a response, `write` to assign a response directly into the provided mutable slot, or `service_route` to prepare a key for a service. The [repository tests](bloodline/tests.blood) show how one route uses interchangeable stateful and failing layers. The service receives the key and native request. It can declare dependencies through its layer.
3. The [default mapper](bloodline/input.blood) returns a JSON error code. TooLarge maps to 413, Invalid and Field map to 422, Denied to 403, Missing to 404, Method to 405 and Internal to 500. Use `app.map_errors` to expose selected field names. The [custom mapper test](sample/tests.blood) keeps submitted values private. Allow survives 405 mapping.
4. Feature hooks run in registration order on success, handler failure and guard denial. Use `bloodline.header(mut res, name, value)` to replace a header. Unmatched paths and wrong methods have no matched hooks. Transport errors and process traps are outside this lifecycle.

Callbacks are synchronous and noncapturing. Responses are buffered. The ordinary return path clones the response for ownership. For larger payloads the [write example](sample/payload.blood) avoids that copy. Run `blood map --sig 'bloodline.*'` for signatures.

</details>

<details>
<summary><strong>Developer experience and earlier benchmarks</strong></summary>

The [feature and edit-loop benchmark](FEATURES.md) compares Bloodline with ten API frameworks on a three-route application. It includes validation, guard composition, generated OpenAPI checks, source size and time from an edit to a passing HTTP contract.

The [eleven-server comparison](DX.md) covers a guarded endpoint, code size, startup, throughput and observability overhead. The [reproduction guide](bench/dx/README.md) includes the raw logs and commands.

See the [Blood 0.0.25 rerun](bench/next/core.md) for the current core results, including plain Blood and Elysia.

## Earlier four-route loopback benchmarks

Median requests per second on one Apple M4 Pro, with Blood 0.0.23 and Elysia 2.0.0-rc.13 on Bun 1.5.0.

| Workload | Bloodline | Plain Blood | Elysia 2 RC |
|---|---:|---:|---:|
| GET / | 205,116 | 202,964 | 192,333 |
| GET /users/42 | 186,180 | 205,168 | 171,072 |
| POST /users with JSON validation | 192,448 | 185,993 | 156,038 |
| GET /orders/42 with a role guard | 202,670 | 195,391 | 170,712 |

The four-route rerun used three 3-second trials per cell, 64 connections and a 1-second warmup. Bloodline led Elysia by 23.3% on validated POST and trailed plain Blood by 9.3% on ID lookup. These short, synthetic tests measure this host and workload. See the [rerun report](RERUN.md) for latency, memory, allocations and the larger routing table. The [original report](REPORT.md) preserves the v0.1.0 measurements and ten proposed improvements.

</details>

## Contribute

Run `sh tests/verify.sh` to check the library, starter, route inventory and live HTTP behavior. The [contribution guide](CONTRIBUTING.md) explains how to add a feature and test accepted and rejected requests.

Bloodline is [MIT licensed](LICENSE). Dependencies retain their own licenses.
