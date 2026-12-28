# Working on a protected API

Use Blood 0.0.25 and run the CLI from this checkout. The CLI finds the workspace from your current directory. You can keep the CLI in the checkout and work in a separate starter.

```sh
cli="$PWD/bloodline-cli"
"$cli" doctor
"$cli" new ../orders-api
cd ../orders-api
blood pkg fetch
"$cli" add feature invoices
"$cli" add route invoices deliver
"$cli" routes
"$cli" openapi > openapi.json
"$cli" test invoices
"$cli" dev -- --once
```

Run `"$cli" dev` for continuous checks. Use `blood test` for the entire application. The repository's full gate also builds native servers and exercises the transport.

The generator targets the starter's projects feature. It adds an invoices module under the existing project guard, inherits the verified member through `.scope()`, and writes tests for denial and request validation. The generated preview accepts a note. It has no external effects. Replace the starter's deny function with an application verifier before expecting successful responses over HTTP. Keep the test identity in the tests.

## Access review

`routes` prints the registered endpoints. `openapi` writes the document offline. Neither command opens a listener. The starter serves only its health check anonymously. The repository sample also permits its public user examples. The two applications have separate reviewed lists.

```sh
./bloodline-cli openapi > bin/sample.json
python3 tools/policy.py --allowlist tests/public-allowlist.txt --openapi bin/sample.json
python3 tools/contract_cases.py bin/sample.json --format md
```

The access gate treats a registered verifier as evidence that a guard is present. It cannot establish that the verifier implements your application's authorization rules. Generic middleware alone does not count as an identity verifier. Generated cases are offline test inputs. Supply application-specific values and an authorized fixture for cases that should reach validation.

## Choose a route adapter

- Use `guarded_get` for one protected policy check and `serve_pair` for a policy-only API alongside a health check. The [three-route benchmark](bench/dx/features/bloodline.blood) uses a synthetic test header. Never use that header for authentication.
- Use a typed guard for business data. Pass the verified identity to the handler and check ownership before decoding the request.
- Use `.handle` to return a response, or `.write` to fill a response slot directly. Both use the same checks and response hooks. A failed writer discards its partial response.
- Register the OpenAPI endpoint only when intended. The optional pair endpoint serves an immutable document computed at construction. The starter exports the contract offline.

## Limits and uploads

The [quota sample](sample/quota.blood) shows a process-local fixed window after identity verification. A full window refuses new subjects until reset. Share one throttle across workers and release every handle. Distributed quotas require shared external enforcement. `Deadline` checks an injected monotonic time at admission. It does not interrupt a running handler.

The [private storage sample](sample/store_files.blood) runs a separate authorization application on the incoming head using `AdmitUploads`. Only a matched route returning 204 permits the receiver to continue. This application sees headers and an empty body. Its hooks run on the admission decision. The receiver owns the final upload response and cleanup. Use a dedicated policy for this purpose. The sample's role header is a loopback fixture.

## Describe input and output once

The [starter](skills/bloodline/assets/starter/api/projects.blood) attaches a contract to a route after its ownership check. It uses the same closed object for the body and the successful response.

```blood
let draft = bloodline.Shape.new().text("name", 1, 100)
let spec = bloodline.Contract {
    arguments: [bloodline.argument("id", .Path).integer(1, std.u64.MAX)],
    input: .Some(draft.clone()),
    output: .Some(move draft),
}
```

Use `.contract(move spec).handle(preview)`. Declare parameters with `.Path`, `.Query` or `.Header`. Optional arguments still validate present values. Object shapes support strings, signed and unsigned integers, real numbers, booleans, nested objects and arrays. Mark the preceding field optional with `.optional()`. Unknown object members fail by default. `.allow_unknown()` explicitly relaxes one shape.

A failed input contract returns 422. A successful reply that violates its output schema after response hooks is discarded and mapped to an internal error. Use JSON text replies for declared outputs. A handler's domain checks still apply. This is runtime validation and OpenAPI extraction from the explicit declaration. Bloodline does not infer a schema from a handler's Blood type. A handler using `bloodline.json<T>` decodes the validated body again.

## Compose features

Use `locked(move feature)` for the starter shape with one public health route. For an explicit list of public routes start with `secure(prefix, verifier)`, add protected operations with `.get` and `.post`, and finish with `.seal()`. Every public route needs a matching declaration. Review `.report()` before starting the server.

For independently typed feature groups, `compose3` and `compose4` keep each context with its own routes. See the [sample site](sample/main.blood). Blood still needs a concrete HTTP layer for each application. Use `App.mount` for larger sets. The general composition API does not automatically enforce a public allowlist. Run the access review in CI.

## Test without a listener

Within a test that provides your application layer, use the [client](bloodline/client.blood) to build a request and inspect the response.

```blood
let client = bloodline.Client.new()
let reply = client.post("/projects/7/preview").json("{}").send()
reply.expect_status(403)
reply.expect_header("Cache-Control", "no-store")
```

Supply a fixture guard or backend through the application's normal layer wiring. The client has an in-memory cookie jar for tests. Use a separate client per identity and origin. It is not a browser cookie implementation. Keep live checks for sockets, streaming, transport limits and cleanup.

## Observe requests

Wrap an application in `Measure(meter)` to count requests and latency. Register route templates with `MetricsBuilder.declare` before calling `.finish()`. Use `meter.response()` behind an operator-only route, and release owned handles on shutdown. No scrape endpoint is opened automatically. See the [layer test](bloodline/meter_tests.blood). Use [Timing](bloodline/timing_tests.blood) around specific layers to measure inclusive times. Nested durations overlap.

For access events and sampled OTLP/JSON, see the [buffered sample](sample/queued.blood) and [local Collector bridge](tools/OTEL.md). `serve_async_counted` accepts a shared atomic counter for records dropped from the 1,024-entry queue. Read it with `.load(.Relaxed)`. It measures queue saturation only. Collector delivery can fail separately.

Custom instrumentation can use `begin_span` and `RequestSpan.finish`. For downstream calls, pass the active span's `.trace` to code that creates a request with `trace.request(method, url, scope)`. Start with `Trust.none()` and add only approved origins. Disable redirects or check and stamp each final target separately. Stamping removes existing traceparent and tracestate values. It does not remove unrelated credentials or baggage. Prefer a fresh request.

## Reuse route metadata

Resolve repeated names with `param_slots(pattern)` at registration. For fixed route layouts, `param_at(req, 0)` and `number_at(req, 0)` access the first capture. Use the final mounted pattern, including any captures introduced by a parent. Named lookup remains the safer choice for a handler reused under different prefixes.
