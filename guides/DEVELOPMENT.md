# Working on a protected API

See [DX workflows](DX_WORKFLOWS.md) for starter templates, generated clients, request fixtures and the local playground.

Use Blood 0.0.28 and run the CLI from this checkout. The CLI finds the workspace from your current directory. You can keep the CLI in the checkout and work in a separate starter.

```sh
cli="$PWD/bloodline-cli"
"$cli" doctor
"$cli" new ../orders-api
cd ../orders-api
blood pkg fetch
"$cli" add slice finance/invoices
"$cli" add command finance/invoices approve
"$cli" routes
"$cli" openapi > openapi.json
"$cli" test finance/invoices
"$cli" verify finance/invoices
"$cli" dev --fast --once
```

Run `"$cli" dev` to serve the API, watch nested sources and run background checks. Edit `approve` in `api/finance_invoices_rules.blood`. Keep HTTP decoding and response mapping in `api/finance_invoices_handler.blood`. Use `blood test` for the entire application. The repository's full gate also builds native servers and exercises the transport.

The generator targets the starter's projects feature. It adds an invoices module under the existing project guard, inherits the verified member through `.scope()`, and writes tests for denial and request validation. The generated preview accepts a note. It has no external effects. Replace the starter's deny function with an application verifier before expecting successful responses over HTTP. Keep the test identity in the tests.

## Access review

`routes` prints the registered endpoints. `openapi` writes the document offline. Neither command opens a listener. The starter serves only its health check anonymously. The repository sample also permits its public user examples. The two applications have separate reviewed lists.

```sh
./bloodline-cli openapi > bin/sample.json
blood run tools/policy.blood -- --allowlist tests/public-allowlist.txt --openapi bin/sample.json
blood run tools/contracts/contract_cases.blood -- bin/sample.json --format md
blood run tools/security_regression.blood -- --quick
```

The last command runs the named security cases with the same policy and strict checks, each step bounded by a fixed byte cap and deadline, so an oversized or partially executed step fails instead of passing on cached results. Use it after any change to origins, sessions, uploads, limits or public declarations. One of its steps reads the skill effectiveness ledger, so a sweep that was never recorded fails the gate; record each sweep with `blood run tools/skill_effectiveness.blood -- --record`. The daily sweep runs as a scheduled task in the agent client at 02:00 local, in a fresh session, and is not started from this repository — an interrupted schedule therefore shows up as a missing ledger row. See [security regression coverage](../tests/security/README.md).

The access gate treats a registered verifier as evidence that a guard is present. It cannot establish that the verifier implements your application's authorization rules. Generic middleware alone does not count as an identity verifier. Generated cases are offline test inputs. Supply application-specific values and an authorized fixture for cases that should reach validation.

## Choose an endpoint

Start with `.handle(fn)` for ordinary requests. Choose `.input<C, Draft, Handler>()` for a JSON body or `.typed<C, Model, Handler>()` to combine body, path, header and query slots. Commands add action permissions, revision checks and replay handling. Use `.write` and static routes when profiling shows response copying or dispatch costs matter.

The [REST starter](../tools/skills/bloodline/assets/starter/api/projects.blood) implements `Representation` on its JSON draft. Its `schema()` returns `Shape.new().text("name", 1, 100).nonblank("name")`. Text limits count Unicode code points. Nonblank rejects strings made entirely of ASCII whitespace and exports the equivalent JSON Schema pattern. The `blank` issue is visible with detailed validation. Keep business checks that need the verified identity in the handler.

```blood
bloodline.guard("/projects", guard)
    .post("/{id}/preview")
    .require(owns_project)
    .limit_body(4096)
    .named("projects.preview")
    .contract(bloodline.Contract { arguments: [bloodline.argument("id", .Path).integer(1, std.u64.MAX)] })
    .output<Member, Draft>()
    .input<Member, Draft, Preview>()
```

The terminal `input` installs the request schema and calls `TypedRoute.call` with the decoded value. `output` installs the response schema. A later `contract` replaces both, so declare arguments first. The compiler needs explicit context, model and adapter types. The JSON struct and shape must agree. A body still requires a decoding pass after structural validation.

### Reuse a route policy

Use `.with` to apply a function that takes and returns a linear chain with the
same identity. The function runs during registration. For example, two project
commands can share the ownership check and request limit.

```blood
priv fn project_write(move route: bloodline.Chain<Member>) -> bloodline.Chain<Member> {
    route.require(owns_project).limit_body(4096)
}
```

Use `.post("/{id}/preview").with(project_write)` before the terminal handler.
A policy can apply another policy with `.with`. Checks run in declaration order
and response hooks unwind in reverse order, including on an early fault.
The [permit example](../examples/sample/routing/chains.blood) composes two policies.

### Load and present a resource

An `AuthorizedLoader<C, Record>` receives the request and verified identity. Scope the lookup to that identity and return a fault on failure. `.load<C, Record, Loader, Handler>()` passes the owned result to `LoadedRoute.call_loaded`. For a read endpoint, `.show_loaded<C, Record, View, Loader, Presenter>()` projects it to a JSON `Representation` and checks the output after response hooks. The stored record can contain private fields and needs no JSON implementation. See the [working examples](../bloodline/contracts/endpoints_tests.blood).

Ordinary `.load` runs once at the handler boundary after contract checks.
For a write that needs an authorized record before validation, use
`.load_input<C, Record, Draft, Loader, Handler>()`. On success,
`LoadedInputRoute.call_loaded_input` receives both the record and decoded draft.
Models generated with `model --body-only` implement `Representation` using the
same shape as their standalone decoder. Use `.require` for an ownership check
that needs no record. `bloodline.context(req, member)` optionally pairs a cloned
identity with the unique caller-supplied request ID. Treat that ID as untrusted metadata.

Implement `Permission<Member>.rule()` with your feature's catalog and use `.allow<Member, EditProject>()` or `.revise_as<Member, ApproveDeal>(...)`. The [approval example](../examples/sample/features/business.blood) combines the permission with an ownership check. Registration still requires a verifier.

### Select resource operations

```blood
bloodline.guard("/projects", guard).resource("projects")
    .index(list).show(show).store(create).finish()
```

This creates `projects.index` and `projects.store` on the collection, and `projects.show` on `/{id}`. Add `.update` for PATCH or `.destroy` for DELETE. Use `.action(.Store, configure)` in place of `.store(create)` when the operation needs a custom limit, permission or schema. The configuration function consumes a pending `Chain<C>` and returns a completed `Feature<C>`. Mounts preserve names. Aliases remain callable and reverse links use the canonical route.

## Write a typed endpoint

The [users feature](../examples/sample/features/users.blood) binds a path value once and returns JSON directly.

```blood
priv fn find(ctx: bloodline.Public, id: u64) -> Result<http.Response, bloodline.Fault> {
    bloodline.ok(User { id, name: "Ada" })
}

pub fn routes() -> bloodline.Feature<bloodline.Public> {
    bloodline.public_group("users", "/users")
        .get("/{id}").named("users.show").path_uint("id").handle(find)
        .post("").write(create)
}
```

- Use `.path_uint("id", 1, 100)` for inclusive bounds. Omitting both accepts the entire unsigned 64-bit range. Declare that argument once. Other arguments in the contract are still checked. A handler receives the verified context and the selected number. Use `.write` to fill a mutable response directly, as in `examples/sample/features/orders.blood`. Returning a fault discards any partial response. Use `.lookup` on the bound path to return a model through the existing `Lookup` trait.
- After mounting, `site.links().url("users.show", [("id", "42")])?` renders the canonical path. Aliases remain callable. Registration rejects invalid and duplicate names. Explicit `Links.bind` remains available.
- For a large JSON response, use `.write` and assign the response to the handler’s `mut reply` parameter. The [user creation handler](../examples/sample/features/users.blood) writes its 201 response this way to avoid copying the body on return.
- Return `ok(value)`, `created(value)` or `accepted(value)` for JSON with status 200, 201 or 202. Use `no_content()` for an empty 204.
- Use [create_checked](../bloodline/http/responses/created_tests.blood) with a shape and one type implementing `Domain` and `Create`. The shape checks the wire body, the domain rule checks the decoded draft, and creation receives the verified context. A successful model becomes JSON with status 201.
- Use [Feature.crud](../examples/sample/catalog.blood) when you want all three operations together. It registers a single-item GET, a paginated collection GET and a collection POST. The same body limit applies to each. Use individual registrations for subsets.
- Use [on_fault](../bloodline/http/responses/fault_override_tests.blood) to replace one fault kind. All other kinds use the configured mapper. To expose field names, pass an explicit allowlist to [field_error](../bloodline/validation/field_faults_tests.blood) in the field callback. The default 422 response stays generic.

## Choose a route adapter

- Use `guarded_get` for one protected policy check and `serve_pair` for a policy-only API alongside a health check. The [three-route benchmark](../bench/dx/features/bloodline.blood) uses a synthetic test header. Never use that header for authentication.
- Use a typed guard for business data. Pass the verified identity to the handler and check ownership before decoding the request.
- Use `.handle` to return a response, or `.write` to fill a response slot directly. Both use the same checks and response hooks. A failed writer discards its partial response.
- Register the OpenAPI endpoint only when intended. The optional pair endpoint serves an immutable document computed at construction. The starter exports the contract offline.

## Limits and uploads

The [quota sample](../examples/sample/features/quota.blood) shows a process-local fixed window after identity verification. A full window refuses new subjects until reset. Share one throttle across workers and release every handle. Distributed quotas require shared external enforcement. `Deadline` checks an injected monotonic time at admission. It does not interrupt a running handler.

The [private storage sample](../extensions/file-storage/example/main.in) runs a separate authorization application on the incoming head using `AdmitUploads`. Only a matched route returning 204 permits the receiver to continue. This application sees headers and an empty body. Its hooks run on the admission decision. The receiver owns the final upload response and cleanup. Use a dedicated policy for this purpose. The sample's role header is a loopback fixture.

## Describe input and output once

The [starter](../tools/skills/bloodline/assets/starter/api/projects.blood) attaches a contract to a route after its ownership check. It uses the same closed object for the body and the successful response.

```blood
let draft = bloodline.Shape.new().text("name", 1, 100)
let spec = bloodline.Contract {
    arguments: [bloodline.argument("id", .Path).integer(1, std.u64.MAX)],
    input: .Some(draft.clone()),
    output: .Some(move draft),
}
```

Use `.contract(move spec).handle(preview)`. Declare parameters with `.Path`, `.Query` or `.Header`. Optional arguments still validate present values. Object shapes support strings, signed and unsigned integers, real numbers, booleans, nested objects and arrays. Mark the preceding field optional with `.optional()`. Unknown object members fail by default. `.allow_unknown()` explicitly relaxes one shape.

An open shape accepts extra fields only when the entire JSON document is unambiguous. Each object must have unique decoded names, including inside arrays and extra fields. Names are case-sensitive. The document can contain at most 16 nested objects and arrays, counting the root. An unpaired Unicode surrogate escape fails validation. These rules also apply to detailed validation and declared JSON responses.

A failed input contract returns 422. A successful reply that violates its output schema after response hooks is discarded and mapped to an internal error. Use JSON text replies for declared outputs. A handler's domain checks still apply. This is runtime validation and OpenAPI extraction from the explicit declaration. Bloodline does not infer a schema from a handler's Blood type. A handler using `bloodline.json<T>` decodes the validated body again.

## Compose features

Use `locked(move feature)` for the starter shape with one public health route. For an explicit list of public routes start with `secure(prefix, verifier)`, add protected operations with `.get` and `.post`, and finish with `.seal()`. Every public route needs a matching declaration. Review `.report()` before starting the server.

For independently typed feature groups, `compose3` and `compose4` keep each context with its own routes. See the [sample site](../examples/sample/main.blood). Blood still needs a concrete HTTP layer for each application. Use `App.mount` for larger sets. The general composition API does not automatically enforce a public allowlist. Run the access review in CI.

## Test without a listener

Within a test that provides your application layer, use the [client](../bloodline/testing/client.blood) to build a request and inspect the response.

```blood
let client = bloodline.Client.new()
let reply = client.post("/projects/7/preview").json("{}").send()
reply.expect_status(403)
reply.expect_header("Cache-Control", "no-store")
```

Supply a fixture guard or backend through the application's normal layer wiring. Use a separate test client per identity and origin. Its in-memory jar checks cookie names, prefix requirements and size when reading Set-Cookie. Use `reply.headers("Set-Cookie")` to inspect raw lines, including rejected cookies. The jar does not enforce browser delivery rules for HTTPS, domain or path. Keep live checks for sockets, streaming, transport limits and cleanup.

## Observe requests

Wrap an application in `Measure(meter)` to count requests and latency. Register route templates with `MetricsBuilder.declare` before calling `.finish()`. Use `meter.response()` behind an operator-only route, and release owned handles on shutdown. No scrape endpoint is opened automatically. See the [layer test](../bloodline/observability/meter_tests.blood). Use [Timing](../bloodline/observability/timing_tests.blood) around specific layers to measure inclusive times. Nested durations overlap.

Create `DecisionMetrics.new()` to count framework decisions with the fixed
`stage` and `outcome` labels of `bloodline_decisions_total`. Pass the meter
to `Pressure.with_decisions` with `Shed`, `RequestControl.with_decisions` with
`Controlled`, or `ReplayStore.with_decisions` alongside the usual constructor
arguments. For route-derived capacity, pass the result of `site.pressure(limit)?`
to `Pressure.measured(move pool, meter)` before sharing the pool with workers.
The admission stage counts initial attempts. The queue stage counts tickets
that start, expire or are cancelled. The replay stage counts claim outcomes
before command execution. Measured pools and stores retain their own handles.

Use `ServeMeasured(move site, meter)` for a single site, or call
`Locked.handle_measured(req, meter)` or `Mounted.run_measured(app, req, meter)`
in a custom application layer. These count route permit outcomes and conditional
read decisions during dispatch. Keep the meter alive while the app serves.
Serve `meter.response()` through an operator-authorized endpoint and call
`meter.release()` on your owned handle during shutdown. Request data, queue
tickets and replay keys never become labels. See the
[decision metrics tests](../bloodline/observability/decisions_tests.blood).

For access events and sampled OTLP/JSON, see the [buffered sample](../examples/sample/transport/queued.blood) and [local Collector bridge](../tools/OTEL.md). `serve_async_counted` accepts a shared atomic counter for records dropped from the 1,024-entry queue. Read it with `.load(.Relaxed)`. It measures queue saturation only. Collector delivery can fail separately.

Custom instrumentation can use `begin_span` and `RequestSpan.finish`. For downstream calls, pass the active span's `.trace` to code that creates a request with `trace.request(method, url, scope)`. Start with `Trust.none()` and add only approved origins. Disable redirects or check and stamp each final target separately. Both `Trace.stamp` and `strip_traceparent` remove every copy of `traceparent`, `tracestate` and `baggage`. Stamping does this even when the destination is untrusted or span creation fails. Only a trusted destination gets a new child traceparent. Use a fresh request because cookies, authorization and other application headers remain untouched.

Keep inbound parent trust disabled unless a trusted component sanitizes incoming headers. With `trust_parent` enabled, a missing, repeated, invalid or oversized traceparent (over 512 bytes) leaves the request on its local trace. The [collector bridge](../tools/OTEL.md) sends the configured path but leaves it out of diagnostics.

## Reuse route metadata

Resolve repeated names with `param_slots(pattern)` at registration. For fixed route layouts, `param_at(req, 0)` and `number_at(req, 0)` access the first capture. Use the final mounted pattern, including any captures introduced by a parent. Named lookup remains the safer choice for a handler reused under different prefixes.

## Running a managed service

Run `blood run sample.managed.main` from the checkout. The sample binds loopback port 18643. Try `curl -i http://127.0.0.1:18643/health/ready`, then stop the process with Ctrl-C. The integration test also sends SIGTERM and checks the exit code.

```blood
let site = bloodline.modules<bloodline.Public>()
site.bind(bloodline.public_group("greeting", "").get("/").timeout(250).handle(sample.hello))
site.declare(.Get, "/")
let gate = bloodline.Drain.new(1500)
defer gate.release()
let pool = bloodline.Pressure.new(64, [16])
defer pool.release()
provide { bloodline.Unconfigured, bloodline.StrictTimedServe(site.timed(1000), bloodline.Strict.new()),
    bloodline.Shed(pool), bloodline.Shutdown(gate) } {
    bloodline.serve_managed(18643, gate, bloodline.StopRequest.new(), bloodline.DrainOptions { drain_ms: 1500 })?
}
```

- **Startup policy.** The listener compiles the application before opening a socket. Strict registration checks the exact public allowlist and rejects protection by middleware alone, body limits over 64 KiB, writes without an input shape and publicly served OpenAPI. Review exceptions with `Strict.review(method, path)`, `allow_body(bytes)` and `allow_docs()`. Remove stale exceptions. The ordinary registration API remains available.
- **Deadlines.** The smaller of the site default and every route timeout wins. The clock starts after routing, when handling begins. A zero limit or a timed route mounted on an ordinary site fails registration. A late success becomes HTTP 408. Use `handle_until` to receive a monotonic `Deadline` alongside the request and context. Pass `deadline.budget()` into cooperative work, clamp downstream timeouts with `timeout_ms`, share or narrow the budget and release every handle. Cancelling a handle signals its siblings. A synchronous function cannot be interrupted and a timeout cannot reverse a completed write.
- **Concurrency.** Use `.concurrency(16)` on the route and `site.pressure(64)` after mounting. If you manage registration order yourself, the low-level constructor `Pressure.new(64, [16])` allows 64 active handlers globally and 16 on route ID zero. Other IDs share the global limit. Index limits by registration order. `Shed` returns 503 with Retry-After when full. On a worker pool, share one handle across workers. A single synchronous reactor dispatches one handler at a time. For a worker scheduler, pass a queue size (capped at 4,096) and call `enter(route, true)`. Park a queued ticket externally, call `resume(ticket)` when capacity becomes available and cancel it on timeout or disconnect. Pair each running admission with `defer pool.leave(route)`. The layer never sleeps or queues a socket.
- **Probes.** The opt-in layer serves GET and HEAD on unclaimed paths. Use `/health/startup` for initialization, `/health/live` for process liveness and `/health/ready` or `/health` for readiness. Existing registered routes take precedence. Probe handlers sit outside the route inventory. Do not expose them publicly by accident. Readiness tells a balancer when to send traffic. Begin a drain to refuse new work and count remaining handlers.
- **Shutdown.** The HTTP reactor stops accepting connections on SIGINT or SIGTERM and enforces the configured drain period on connections. An application stop request is observed on the polling interval. The readiness gate can also be drained explicitly before stopping the listener to give a load balancer time to react. The reactor cannot preempt blocking application code.
- **Dispatch.** Mounting resolves path slots against the final prefixed or aliased path and records which checks and response validators are present. Empty middleware lists can skip the scope walk. The route verifier still runs and response hooks keep their original order.

### Set a concurrency limit on a route

Use `.concurrency(16)` on the route chain and build the pool from the site after all routes are mounted. The site assigns the route IDs when you mount features, so moving a feature also moves its limits. `pressure` is available on `Single`, `Pair`, `Compose`, `Locked`, `Modules` and `App`.

```blood
let routes = bloodline.public_group("greeting", "").get("/").concurrency(16).handle(sample.hello)
let site = bloodline.single(move routes)
let pool = site.pressure(64)?
defer pool.release()
provide { std.sys.Host, bloodline.Unconfigured, bloodline.Serve(move site), bloodline.Shed(pool) } {
    bloodline.serve_auto(18643)?
}
```

Every admitted request counts toward the global limit of 64. The greeting route admits up to 16 at once. An alternate path registered with `Feature.alias` receives its own limit. Both limits must be positive. `Shed` returns HTTP 503 with `Retry-After: 1` when either limit is reached and releases each claim after dispatch, including when a route guard denies the request.

## Reviewing a change

From the framework checkout, save an OpenAPI baseline before editing a route. After editing, run the remaining commands in the same workspace.

```sh
mkdir -p bin
./bloodline-cli openapi > bin/baseline.json
./bloodline-cli routes --detailed > bin/routes.txt
./bloodline-cli routes --explain
./bloodline-cli inspect GET /users/42 --json
./bloodline-cli policy check
./bloodline-cli openapi diff bin/baseline.json --json
./bloodline-cli test --contracts > bin/cases.json
./bloodline-cli bench --smoke --requests 100 --json
./bloodline-cli size --json
./bloodline-cli model --namespace sample.notes --name CreateNote --field text:text:1:80 > bin/notes.blood
```

Route inspection uses offline templates. It displays registration metadata, including the declared route timeout, before a site default clamps it. Use the policy check alongside the diff to catch changes in public access. Pass `--allowlist FILE` for a custom application. The contract command runs native tests filtered by `contract` and emits offline vectors. Applications still need fixtures that exercise their own identities and business outcomes. Smoke builds the current workspace and measures sequential requests against its local server. In a generated app, `doctor` and `bench --smoke` follow [the startup port](site/guides/configuration.md#change-the-listener-port). Reserve the full interleaved harness for load comparisons. Gate artifact bytes with `size --max-bytes N`.

### Review route bindings

`routes` keeps its compact format. Use `routes --detailed` for a whole-application snapshot in mount order. Each row includes all hook and check counts, the service operation ID (`operation=none` when absent) and the effective mounted body limit in bytes (`max_body`). Review the diff when changing a registration. Swapping two operations can leave the paths, guards and even the set of operation IDs unchanged.

Call `app.inventory(true)` in a contract test. For an older application, update the library and pass `std.os.args().contains("--detailed")` to `inventory()` in the inventory entry point. Keep a reviewed snapshot independent of the registration code.

### Generate a partial update

```sh
./bloodline-cli model --body-only --namespace sample.notes --name EditNote \
  --field text:text_bytes:1:80:optional --field pinned:flag:optional
```

Body fields are required by default. Append `:optional` to any field declaration to generate an `Option<T>` and omit the field from the schema's required list. Omission decodes to `.None` and an explicit `false` to `.Some(false)`. Present values still have to satisfy the declared bounds. Explicit `null`, duplicate keys and unknown fields fail validation. An all-optional shape accepts `{}`. Decide in the handler whether an empty update is meaningful.

`--body-only` emits a public struct, shape and raw body decoder. Check the media type and request size before decoding. Omit that flag to generate the route adapter and contract too. Review the generated handler before adding it to your application.

For multiple request sources, implement `TypedModel` with `typed_shape()` and `typed_slots()`. Map names explicitly with `from_path`, `from_header` and `from_query`. Implement `TypedRoute<Context, Model>` on a handler type and finish a chain with `.typed<Context, Model, Handler>()`. Wire values arrive as strings. The decoder refuses collisions between sources and duplicate body keys. See `bloodline/validation/typed_tests.blood` for a four-source request and its generated contract.

Header names compare without regard to ASCII case. Keep one contract argument and one binding per header. To supply two model fields from the same value, use one declaration such as `from_header("X-Team", ["team", "team_id"])`. Separate bindings for `X-Team` and `x-team` fail registration. Standalone `headers_as` and `slots_as` reject the same conflict before reading values. Query and path names remain case-sensitive.

## Opt-in HTTP modules

Enable modules individually with `bloodline-cli extensions enable NAME` in the target workspace. Use `bloodline-cli packs enable NAME` to install a group from the [extension catalog](../extensions/CATALOG.md). Then compose the chosen API in application code. The test suite checks isolated installation and compares the release output with unused modules enabled.

| Module | Where to use it | Boundary |
| --- | --- | --- |
| `instrumentation` | Call `site.instruments(MetricsOptions {})` before moving the site. Share a handle for scraping, then wrap the app with `Instrumented`. | Route labels come from the registered table. Keep the same route order. Expose metrics on an explicitly protected endpoint and release retained handles. Logs and sampled spans still use `Observe`. |
| `trusted-proxy` | Pass a trusted CIDR list and a hop bound to `Proxy.trust`. Pass the real peer and TLS state in `Transport` to `client`. | Blood HTTP requests lack the original socket address. Use a transport that supplies it. Never populate the peer from a header. |
| `compression` | Call `encode_reply` for bounded gzip or opt into live Brotli with `Encoding { allow_brotli: true }`. Use `serve_artifact` for prebuilt variants. | Use only for public content. Brotli wins equal weights and uses its default quality. `level` controls gzip only. |
| `response-cache` | Wrap a public app with `Cached` or call `Cacheable.answer` on a selected response. Use `last_modified` for known modification times. | Choose the final encoded representation before computing an ETag. Test GET, HEAD, conditional 304s and cache exclusions together. |
| `auth` | Mount `email_routes(prefix, origin)` and `session_routes(prefix, verify)` on one site, then bind the account, challenge, session and mail ports the flow reads. `new DEST --with auth` also copies the numbered migrations to `sql/`. | The account directory stores the canonical email address. Challenges store code digests and sessions store handle digests. The two email routes are public and origin-checked: the trusted origin, the separate secrets and a real delivery sink come from the application, and a development fixture fails production checks. Read the migrations before any of them runs. |

### Configure trusted proxies

Build the policy once at startup. For example, `Proxy.trust(["10.20.0.0/16", "2001:db8::8"], 1)` trusts the named network and one IPv6 address. The hop bound allows one additional trusted intermediary behind the connecting peer. Zero still accepts a client address from the connecting gateway. A hop count alone never grants trust.

- Supply bare IPs or network bases with their prefix lengths. Remove ports, brackets and whitespace. A zero prefix or a CIDR with host bits set fails setup. IPv4 and IPv4-mapped IPv6 match only their own address family.
- A trusted connection must now include either `Forwarded` with a `for` parameter or `X-Forwarded-For`. A scheme or host alone is insufficient. Use one header family. Limit each field value to 1,024 ASCII bytes. The resolver reads right to left and takes scheme and host overrides only from the immediate gateway.
- In `Forwarded`, quote IPv6 addresses and authorities with ports. Each parameter name must be unique within its element. The supported subset excludes escapes and quoted commas or semicolons.
- Use ASCII DNS labels, dotted IPv4 or bracketed IPv6 for the host. Keep the authority within 253 bytes. Ports must be decimal from 1 through 65535 without leading zeroes. Use a separate host allowlist for routing.
