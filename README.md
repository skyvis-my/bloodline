<img src="assets/icon.svg" width="64" height="64" alt="">

# Bloodline

[Website](https://skyvis-my.github.io/bloodline/) · [Quickstart](https://skyvis-my.github.io/bloodline/start.html) · [Benchmarks](https://skyvis-my.github.io/bloodline/comparison.html)

A small native Blood library for HTTP APIs. A feature owns its paths, input types, handlers and policy. The application mounts features in one place. Blood's first-party `http` package compiles the routes and serves the requests.

Experimental, targeting Blood 0.0.23. The sample listens on IPv4 loopback only. The default sample denies protected requests until you supply a verifier. Only test and benchmark fixtures accept a simulated role.

## 0.3.0 development build

[Grouped routes, multipart files and signed sessions](FILES.md) covers inherited guards, file limits, image checks, CSRF and a separate single-client streaming listener. See the [Blust and ten-framework comparison](bench/dx/uploads/README.md) for release builds, raw samples and memory tradeoffs.

[API testing across eleven apps](bench/dx/features/CONTRACTS.md) covers ten native regression tests, shared request checks and differences in media type and routing behavior.

[Route middleware](MIDDLEWARE.md) supports typed, cumulative checks and scoped response hooks. The [chain benchmark](bench/dx/chains/README.md) compares Bloodline, Elysia and Hono at five depths.

```blood
let orders = bloodline.guard("/orders", member)
    .get("/{id}").require(can_read).handle(read)
    .delete("/{id}").require(admin).require(owns_order).handle(remove)
```

[Development and verification results](ITERATION.md) cover the updated three-route app and ten peer frameworks. The [starter](skills/bloodline/assets/starter/api/main.blood) uses typed `pair` composition with a health check and a deny-by-default project guard. [The contract fixture](bench/dx/features/bloodline.blood) shows `post_uint` validation and opt-in OpenAPI. Its simulated identity and public schema are for tests only. See [buffered telemetry](SECURITY.md#optional-buffered-delivery) for delivery tradeoffs.

Run `sh tests/verify.sh` for the complete local gate. To edit limits interactively, run `python3 bench/dx/features/run.py bin/rules-session --interactive` with an unused output directory and enter a positive maximum per line. Rebuild after source changes.

## v0.2.0 prerelease

The typed feature API changes route registration and application wiring. See [migration from v0.1.0](#migrating-from-v010), [security and observability](SECURITY.md), and the [development skill](skills/bloodline/SKILL.md).

In a single guarded GET benchmark, Bloodline recorded 234,619 median requests per second on an Apple M4 Pro. The [eleven-server comparison](DX.md) includes code size, startup and the cost of logging and sampled traces. The [separate four-route rerun](RERUN.md) covers validation, response allocation and concurrency. Both used synthetic loopback traffic.

## Develop with the Bloodline skill

The [Bloodline skill](skills/bloodline/SKILL.md) includes tested application templates, feature composition, service wiring, telemetry and verification guidance for this checkout. To install it in Codex from the repository root, link it once into an unused skill path.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
ln -s "$PWD/skills/bloodline" "${CODEX_HOME:-$HOME/.codex}/skills/"
```

In a new session try `$bloodline add a guarded project endpoint and test resource isolation`. The separate Blood language skill is useful for compiler diagnostics.

To generate a standalone workspace without an agent, run `python3 skills/bloodline/scripts/new.py ../my-api`. The generator copies this checkout's library and license into a new directory. Existing directories are refused. From the generated root run `blood pkg fetch`, `blood test` and `blood run api.main`. The starter serves GET /health on 127.0.0.1 port 18486. The protected preview remains denied until a real guard is wired.

## Run the sample

Install [Blood 0.0.23](https://github.com/anomalyco/blood/releases/tag/v0.0.23) with its matching standard library and Clang 16 or newer. From the checkout root run

```sh
blood pkg fetch
blood test
blood run sample.main
```

In another terminal try

```sh
curl -i http://127.0.0.1:18481/
curl -i http://127.0.0.1:18481/users/42
curl -i -H 'Content-Type: application/json' -d '{"name":"Ada","age":36}' http://127.0.0.1:18481/users
curl -i http://127.0.0.1:18481/orders/42
curl -i -H 'x-demo-role: member' http://127.0.0.1:18481/orders/42
```

Expect `hello`, a user, a 201 echo and two 403 denials. A caller cannot acquire a member identity by setting the demo header on the default sample. The last two responses carry `Cache-Control: no-store`. Data is synthetic and nothing is persisted. Stop with Ctrl-C. Bun is needed only for the [benchmark](REPORT.md).

## Security and observability

Routes require an explicit `public_group`, `guard` or `guarded` decision. For a single policy-only GET use [guarded_get](sample/quick.blood). For member data use a typed guard. Every feature starts with a 64 KiB request body cap. Set `feature.limit_body(8192)` before mounting to lower it. Application responses receive nosniff. Guarded responses and application errors receive no-store, even if a hook sets a conflicting header.

The sample writes structured access logs to stderr and returns a generated request ID. Trace export is off by default. See [security and telemetry](SECURITY.md) for the trust boundary, OpenTelemetry configuration, exclusions and operational limits.

## Add a route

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

## Install and compose

Copy `bloodline/` into your workspace, add it to `members`, and merge the grants from [workspace.blood](workspace.blood). Add both dependencies from [sample/package.blood](sample/package.blood) to your program's manifest. Keep your program's own name and entry point. Run `blood pkg lock` then `blood test`.

For a single public feature, use `bloodline.single(move feature)` and the built-in `bloodline.Serve` layer as in [the payload fixture](sample/payload.blood). For several feature types, follow [Site and Live](sample/main.blood). Mount each feature once, keep its typed mount alongside the app, register the app's routes, and dispatch a matching request to that mount. Always keep mounts with the app that created them. Blood 0.0.23 requires concrete layer types, so adding a new context type requires explicit wiring. A scope's prefix and route suffix concatenate literally.

### Migrating from v0.1.0

- Replace per-route `Scope` values with `public_group` or `guarded` and register callbacks on the returned feature. The shared actor string is gone. Guard contexts must be cloneable.
- Replace positional `number(req, 0)` with `number(req, "id")`. Use `param` for raw UTF-8 strings. These helpers scan ordinary `{name}` captures in the matched pattern. Missing values, invalid unsigned integers and overflow map to 422.
- Replace `body<Draft>` with `json<Draft>(req, validate)`. The [users slice](sample/users.blood) accepts application/json with optional parameters and checks domain rules after decoding. The default derived decoder ignores extra keys. Only declared fields are echoed.
- Replace `bloodline.Live` with `Serve` or your application's layer. Provide a `Backend` implementation or `bloodline.Unconfigured` when no service routes are used.

## Request lifecycle

1. Blood's first-party router compiles the table before listening. The selected feature's guard runs before the handler. A rejected guard skips all handler work.
2. Use `add` for a callback returning a response, `write` to assign a response directly into the provided mutable slot, or `service_route` to prepare a key for a service. The [repository tests](bloodline/tests.blood) show how one route uses interchangeable stateful and failing layers. The service receives the key and native request. It can declare dependencies through its layer.
3. The [default mapper](bloodline/input.blood) returns a JSON error code. TooLarge maps to 413, Invalid and Field map to 422, Denied to 403, Missing to 404, Method to 405 and Internal to 500. Use `app.map_errors` to expose selected field names. The [custom mapper test](sample/tests.blood) keeps submitted values private. Allow survives 405 mapping.
4. Feature hooks run in registration order on success, handler failure and guard denial. Use `bloodline.header(mut res, name, value)` to replace a header. Unmatched paths and wrong methods have no matched hooks. Transport errors and process traps are outside this lifecycle.

Callbacks are synchronous and noncapturing. Responses are buffered. The ordinary return path clones the response for ownership. For larger payloads the [write example](sample/payload.blood) avoids that copy. Run `blood map --sig 'bloodline.*'` for signatures.

## Developer experience and performance

The [feature and edit-loop benchmark](FEATURES.md) compares Bloodline with ten API frameworks on a three-route application. It includes validation, guard composition, generated OpenAPI checks, source size and time from an edit to a passing HTTP contract.

The [eleven-server comparison](DX.md) covers a guarded endpoint, code size, startup, throughput and observability overhead. The [reproduction guide](bench/dx/README.md) includes the raw logs and commands.

## Earlier four-route loopback benchmarks

Median requests per second on one Apple M4 Pro, with Blood 0.0.23 and Elysia 2.0.0-rc.13 on Bun 1.5.0.

| Workload | Bloodline | Plain Blood | Elysia 2 RC |
|---|---:|---:|---:|
| GET / | 205,116 | 202,964 | 192,333 |
| GET /users/42 | 186,180 | 205,168 | 171,072 |
| POST /users with JSON validation | 192,448 | 185,993 | 156,038 |
| GET /orders/42 with a role guard | 202,670 | 195,391 | 170,712 |

The four-route rerun used three 3-second trials per cell, 64 connections and a 1-second warmup. Bloodline led Elysia by 23.3% on validated POST and trailed plain Blood by 9.3% on ID lookup. These short, synthetic tests measure this host and workload. See the [rerun report](RERUN.md) for latency, memory, allocations and the larger routing table. The [original report](REPORT.md) preserves the v0.1.0 measurements and ten proposed improvements.

See [CONTRIBUTING.md](CONTRIBUTING.md). Original code is licensed under [MIT](LICENSE). Dependencies retain their own licenses.
