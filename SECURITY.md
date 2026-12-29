# Security and observability defaults

Bloodline is experimental. It provides application policies and a local example. It has no built-in identity provider, TLS termination or durable audit store. The optional [process-local quota](examples/sample/features/quota.blood) requires an application-verified subject. The optional [session guard](guides/FILES.md#cookies-sessions-and-csrf) enforces CSRF checks for unsafe methods.

See the [security regression report](https://github.com/skyvis-my/bloodline/blob/main/tests/security/README.md) for the OWASP coverage map, ten-framework comparison and raw test results.

## Decide who can call the feature

Use `guarded<C>` with a guard returning a verified, feature-specific context. Establish identity and check authorization for the requested resource inside your application. Use `guarded_get` for a single yes/no policy without member data. A missing guard argument is a compile error. Use `public_group` only for deliberately public endpoints. Review `blood run sample.inventory.main` whenever you add a route.

The default sample rejects every order request. The benchmark and test programs simulate membership with a client-controlled header. Never use fixture mode as authentication. All examples bind to loopback. Only the caller decides which data is safe in a response.

## Bound inputs and responses

- A feature starts at 65,536 body bytes. `limit_body` overrides the limit, including zero. Registration passes it to the HTTP router and dispatch checks buffered bytes before invoking callbacks. The underlying server may apply a lower global limit. Apply transport limits at the edge as well.
- Attach a [contract](guides/DEVELOPMENT.md) to validate closed object shapes, parameters and the final successful JSON reply. With the standalone JSON helper alone, extra keys follow the decoder. Only bind explicitly declared fields. The default fault mapper returns stable error codes with no submitted values.
- The dispatcher finalizes nosniff after hooks, and no-store for protected routes and errors. A live 65,537-byte request produced a transport-level 413 before application dispatch, without the application headers or access event. Configure the edge for those rejections. A shared proxy must respect cache policy.

## Access logs and traces

Wrap your application in the same provide block as [the sample](examples/sample/main.blood). An example configuration for local trace output is

```blood
bloodline.Observe(bloodline.Telemetry {
    service: "orders",
    otlp_stdout: true,
    span_percent: 1,
    trust_parent: false,
})
```

The wrapper writes a JSON event per application request to stderr. Its allowlist contains wall start time, monotonic duration, method, matched route template, status, trace ID and span ID. The response's X-Request-Id matches the locally generated span ID. Unmatched routes use an empty template. Keep secrets out of static route names and service names. The wrapper never copies raw targets, parameter values, headers, cookies, request bodies or response bodies to telemetry. Logging is synchronous and best effort. Losing system entropy drops that request's telemetry and emits a fixed diagnostic.

By default, each request starts a fresh trace. Only enable trust_parent behind a trusted component that sanitizes inbound trace context. A valid W3C traceparent then supplies the trace and remote parent IDs. Invalid input starts a new trace. Local sampling ignores inbound flags. No baggage or tracestate is forwarded.

When enabled, stdout carries newline-delimited OTLP/JSON ExportTraceServiceRequest objects containing HTTP server spans. Reserve stdout for those records. The default sampling rate is approximately 1% with all 5xx responses retained. Use 0 for server errors only or 100 for every request. Sampling does not reduce access logging. The wrapper measures application handling only. It does not send network requests, batch, retry, manage an OpenTelemetry Collector or propagate context into downstream calls. For explicit trusted downstream requests and operator-only metrics, see the [development guide](guides/DEVELOPMENT.md#observe-requests). Pipe stdout to the optional [local Collector forwarder](tools/OTEL.md) for bounded batches and drop reporting. Use backpressure controls, restricted log access and retention limits suitable for the deployment.

[OWASP REST guidance](https://cheatsheetseries.owasp.org/cheatsheets/REST_Security_Cheat_Sheet.html), [OWASP logging guidance](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html), [W3C Trace Context](https://www.w3.org/TR/trace-context/), [OTLP encoding](https://opentelemetry.io/docs/specs/otlp/) and [HTTP span conventions](https://opentelemetry.io/docs/specs/semconv/http/http-spans/) informed these choices.

## Optional buffered delivery

[The native worker example](examples/sample/transport/buffered.blood) supplies PoolTasks and calls `bloodline.serve_async` in place of `http.serve` and Observe. Use this on native targets with a worker available. The example exports every span for testing. Keep the default sampling policy for a lower volume. Only sanitized records enter the 1,024-slot queue. On saturation the newest access event and its possible span are dropped together. The request still gets its ID. Serialization and normal writes happen on the worker. Entropy diagnostics remain synchronous.

Use `serve_async_counted` to inspect queue losses during service through an application-owned counter. On listener return or error the server closes the queue, joins the worker and reports any overflow count to stderr. A stalled sink can delay that join. Abrupt termination can lose queued events and the drop count. Neither delivery mode is a durable audit log.

## Schema exposure

Pair disables public documentation by default. Passing true as the third argument reserves GET /openapi.json and publicly lists the mounted paths and validation metadata. Use only where disclosure is intended. The guard marker describes registration and provides no authentication. Custom guard logic, validation callbacks, response shapes and fault mappers require separate documentation.

## Uploads and browser sessions

See [file handling and sessions](guides/FILES.md) for the multipart subset, private storage requirements, streaming listener limits, signed cookie policy, CSRF checks and revocation responsibilities.


## Explicit policies

The [starter](tools/skills/bloodline/assets/starter/api/main.blood) uses `locked` so registration accepts only the health endpoint without an explicit verifier. `secure` supports additional reviewed declarations. A request check used for validation or telemetry does not make a public route private. Guard implementation and resource authorization remain the application's responsibility.

`Allowed` applies opt-in [CORS](bloodline/security/origin.blood) to an inner HTTP app. Declare the exact origins and headers the application needs. Keep CORS headers in one layer. CORS does not establish caller identity. The [quota example](examples/sample/features/quota.blood) uses the verified context as its subject and returns a bounded retry interval on 429. Deadlines need explicit checks before work and during long operations.
