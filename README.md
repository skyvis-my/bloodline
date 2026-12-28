<img src="assets/icon.svg" width="64" height="64" alt="">

# Bloodline

A small native Blood library for HTTP APIs. A feature owns its paths, input types, handlers and policy. The application mounts features in one place. Blood's first-party `http` package compiles the routes and serves the requests.

Experimental, targeting Blood 0.0.23. The sample listens on IPv4 loopback only. The demo role header is caller-controlled and grants no real identity assurance.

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

Expect `hello`, a user, a 201 echo, a 403 denial, and an order. The last two responses carry `Cache-Control: no-store`. Data is synthetic and nothing is persisted. Stop with Ctrl-C. Bun is needed only for the [benchmark](REPORT.md).

## Loopback benchmarks

Median requests per second on one Apple M4 Pro, using Blood 0.0.23 and Elysia 2.0.0-rc.13 on Bun 1.5.0.

| Workload | Bloodline | Plain Blood | Elysia 2 RC |
|---|---:|---:|---:|
| GET / | 237,438 | 231,742 | 221,051 |
| GET /users/42 | 227,335 | 232,692 | 216,308 |
| POST /users with JSON validation | 235,035 | 231,745 | 180,921 |
| GET /orders/42 with a role guard | 229,351 | 227,954 | 206,107 |

The largest gap was on validated POST. Bloodline handled 29.9% more requests per second than Elysia in that test, with a median trial p99 of 435 µs versus 706 µs. Across all four routes, Bloodline was within 2.5% of plain Blood.

Each result covers three interleaved 3-second trials with 64 connections and a 1-second warmup per trial. The load generator reported no errors across 24,881,354 measured requests. These short tests used small synthetic responses on a shared desktop. They do not predict production capacity.

[Read the full report](REPORT.md) for latency, memory, startup, limitations and reproduction commands. [Raw measurements](bench/results/wrk.jsonl) retain the project's earlier name, Rill.

## Add one route

In [sample/main.blood](sample/main.blood), define a handler in the sample namespace.

```blood
priv fn health(req: http.Request, ctx: bloodline.Context) -> Result<http.Response, bloodline.Fault> {
    .Ok(http.Response.ok("ready"))
}
```

Add `app.add(.Get, "/health", health)` inside `application()` before `move app`. For a feature with several routes, follow [users](sample/users.blood). Each mount receives the same mutable app at startup. A scope is a value passed to the routes it covers. Registering one route never changes the next route's defaults.

```blood
pub fn mount(mut app: bloodline.App) {
    let users = bloodline.Scope { prefix: "/users" }
    app.add(.Get, "/{id}", find, users)
    app.add(.Post, "", create, users)
}
```

## Install in another Blood workspace

Copy the `bloodline/` directory into the workspace, include it in `members`, and merge the grants from [workspace.blood](workspace.blood). Copy both dependency entries from [sample/package.blood](sample/package.blood) into your program's manifest. Keep the program's own name and entry point. Run `blood pkg lock` then `blood test`. Wire the resulting app with `provide { std.sys.Host, bloodline.Live(application()) } { http.serve(18481)? }` in a main function that declares both failures as in the sample. No registry package is required.

## Request lifecycle

1. The [adapter](bloodline/main.blood) registers each method and concatenated prefix/path with the first-party router once. Use a prefix without a trailing slash and a path starting with a slash, or an empty path for the prefix itself. Conflicts fail before listening.
2. A matched route can run one `before` callback. It returns a typed `Context` or a fault. Without a callback, `actor` defaults to the empty string. [Orders](sample/orders.blood) shows how a guard supplies the actor and how a denial skips the handler.
3. Handlers borrow the native request and context. Use `bloodline.number(req, 0)?` for a positional unsigned integer and `bloodline.body<Draft>(req)?` for a type deriving `std.Json`. Check business rules in the slice. The body helper decodes bytes without enforcing a media type.
4. Return `.Ok(response)` or `.Err(.Invalid)`. Faults map to a JSON object with an `error` field. Invalid maps to 422, Denied to 403, Missing to 404, Method to 405 and Internal to 500. Router 405 preserves Allow. Unmatched paths and wrong methods have no matched scope. Protocol errors before dispatch and process traps are outside this mapping.
5. A matched scope's `after` callback can mutate the mapped response even after a failed guard. Each callback is a noncapturing function. Compose additional steps inside it. There is no plugin registry, implicit middleware stack or per-request dependency container.

## Find the code

Start at [application](sample/main.blood) to trace a mount, then open its feature file and [dispatch tests](sample/tests.blood). Run `blood map --sig 'bloodline.*'` for the API. The library currently uses a fixed actor context, buffered bodies, positional parameters and synchronous callbacks. The adapter clones a successful response for ownership. Large bodies and effectful handlers need separate evaluation. See [the measured results and ten priorities](REPORT.md) and [contribution guide](CONTRIBUTING.md).

Original code is licensed under [MIT](LICENSE). Dependencies retain their own licenses.
