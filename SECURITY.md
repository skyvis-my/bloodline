# Security and observability defaults

Bloodline is experimental. It provides application policies and a local example. It has no built-in identity provider, TLS termination or durable audit store. The optional [process-local quota](examples/sample/features/quota.blood) requires an application-verified subject. The [session guard](guides/FILES.md#cookies-sessions-and-csrf) is a layer you choose to install, and once installed it is not optional inside the site: every unsafe method must carry an origin the cookie policy declares, open paths included, and a session must present a matching CSRF token. The [email-code extension](extensions/auth) is the runnable form of that contract.

See the [security regression report](https://github.com/skyvis-my/bloodline/blob/main/tests/security/README.md) for the OWASP coverage map, ten-framework comparison and raw test results.

## Decide who can call the feature

Use `guarded<C>` with a guard returning a verified, feature-specific context. Establish identity and check authorization for the requested resource inside your application. Use `guarded_get` for a single yes/no policy without member data. A missing guard argument is a compile error. Use `public_group` only for deliberately public endpoints. Review `blood run sample.inventory.main` whenever you add a route.

The default sample rejects every order request. The benchmark and test programs simulate membership with a client-controlled header. Never use fixture mode as authentication. Examples bind to loopback; the sample's `pod` bind mode is the one listener that binds every interface, and it takes an explicit argument. Only the caller decides which data is safe in a response.

## Trust a reverse proxy

Forwarding support is opt-in. When using `trusted-proxy`, supply the real socket peer and TLS status in `Transport`. Keep the trusted network list narrow. Configure the gateway to strip client-supplied forwarding fields and write one consistent set of its own. A trusted gateway must send a client address. Missing, malformed or conflicting claims cause `Proxy.client` to return `Denied`. Requests from other peers use the socket address and connection scheme.

Host validation checks syntax only. Use a configured public origin for sensitive links and an application allowlist for accepted hosts. Use verified application identities for authorization. The [proxy configuration guide](guides/DEVELOPMENT.md#configure-trusted-proxies) covers accepted address and header formats.

## Bound inputs and responses

- A feature starts at 65,536 body bytes. `limit_body` overrides the limit, including zero. Registration passes it to the HTTP router and dispatch checks buffered bytes before invoking callbacks. The underlying server may apply a lower global limit. Apply transport limits at the edge as well.
- Attach a [contract](guides/DEVELOPMENT.md) to validate closed object shapes, parameters and the final successful JSON reply. With the standalone JSON helper alone, extra keys follow the decoder. Only bind explicitly declared fields. The default fault mapper returns stable error codes with no submitted values.
- The dispatcher sets `nosniff` after hooks. It replaces cache directives with `Cache-Control: no-store` on protected routes, errors, requests carrying `Cookie`, `Authorization` or `Proxy-Authorization`, and replies setting cookies. This includes public routes. For other sources of identity, such as a custom API key, use a guarded route. Keep outer middleware from overriding these protections.
- When building a 304, `not_modified` uses `no-store` if the original reply set cookies or its `Vary` or `Cache-Control` fields exceed the copy limit.
- A live 65,537-byte request produced a transport-level 413 before application dispatch, without the application headers or access event. Configure the edge for those rejections. A shared proxy must respect cache policy.

### Header declarations

Declare each header once. Bloodline treats `X-Team` and `x-team` as the same HTTP field. A typed model can use a different capitalization from its contract. The two declarations share the contract's bounds, and the header is required if either declaration requires it. Repeated contract rules and conflicting typed bindings fail route registration, including on mounted routes.

Header names with underscores remain distinct from names with hyphens. If a gateway rewrites field names, configure it to reject ambiguous names before forwarding requests.

### Query and form limits

Declared query arguments count all nonempty fields before decoding, including names the route ignores. The default limits are 64 fields and 8,192 raw query bytes. Strict query and URL-encoded form readers count every field position, including empty ones. They reject more than 64 positions before allocating field storage. URL-encoded forms also have a 65,536-byte body limit. An oversized typed query stops validation at that argument.

Use `QuerySchema.read(req)` to set a different budget for a standalone schema. It cannot raise limits on a route's declared arguments. Raw access through `query_text(req)` or `req.query()` leaves application-specific parsing limits to the caller.

### Request bodies and file types

The JSON body reader, command parser, shape validators, `post_uint`, `exact_object`, `batch_lanes` and `changes` enforce a depth limit of 16 containers and reject unpaired surrogate escapes and duplicate decoded names. The root object or array counts as one level. The checks include ignored fields. For instance, `"name"` and `"\u006eame"` name the same member. Ordinary keys in separate objects can repeat.

`post_uint` and `.validate(UIntField { … })` accept exactly one declared JSON member by default. Its decoded name must match case exactly. An extra member returns 422 before the handler runs. If a route deliberately selects one value from a larger document, `allow_unknown: true` permits extra members. Use only the validated number for the write. The original request still contains the other fields.

Use a closed shape to control which fields a caller may supply. `exact_object` checks the number of fields, and `batch_lanes` checks the lane structure and counts. Callers still validate the allowed names, item contents and permissions. Callers that supply already parsed values to `partial_batch` must validate the original JSON before conversion.

The built-in JSON, form and multipart decoders accept a single Content-Type up to 1,024 bytes. Supply uncompressed bytes with no Content-Encoding or one `identity` value. If a trusted gateway decompresses requests, have it enforce a decoded size limit and remove the coding it consumed.

JSON accepts `application/json` with up to eight distinct parameters. If present, charset must be UTF-8. For example, `application/json; profile=v1; charset=utf-8` is valid. Unknown, well-formed parameters do not enable additional decoders. Forms retain their narrower UTF-8 rule. Buffered and streamed multipart bodies require one explicit boundary.

Buffered multipart forms reject any name shared by a file and a text field before returning the form. This applies in either order, including empty text values. Use a separate field name for metadata.

The framework registers the aggregate byte budget of each `.multipart().file(...)` route with the HTTP router. The file count, per-file bytes, text fields and framing all contribute to that budget. Tighter limits still apply. Invalid policies fail registration. Image allowlists require the PNG or JPEG inspector and a positive pixel limit. See the [upload guide](guides/FILES.md) for the exact scope.

The generic `multipart` reader and streaming `decoder` refuse declared `image/*` uploads. Use a managed image route or `image_part` from `image-validation` for buffered images. A stream error clears the current output and closes the decoder. Discard any previously staged bytes on failure. `Storage.receive` does this automatically.

A file part or attachment with a media type must name one concrete type and subtype. Conflicting parameters, incomplete values and wildcard types fail validation. A valid media declaration does not verify file contents. Use content inspection for formats that need it.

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

By default, each request starts a fresh trace. Only enable trust_parent behind a trusted component that sanitizes inbound trace context. A single valid W3C traceparent of at most 512 bytes can then supply the trace and remote parent IDs. Invalid, repeated or oversized context keeps the locally generated trace. Local sampling ignores inbound flags. Bloodline does not parse incoming baggage or tracestate.

For outbound calls, `Trace.stamp` clears all copies of `traceparent`, `tracestate` and `baggage` before checking the destination. Only an explicitly trusted origin receives a fresh child traceparent. Start with a fresh request and check each redirect separately. Trace trust does not authorize forwarding cookies, authorization headers or other application data. Trace configuration errors replace submitted URLs with `[redacted]`. The local OTLP forwarder logs only the validated collector origin and omits the path.

When enabled, stdout carries newline-delimited OTLP/JSON ExportTraceServiceRequest objects containing HTTP server spans. Reserve stdout for those records. The default sampling rate is approximately 1% with all 5xx responses retained. Use 0 for server errors only or 100 for every request. Sampling does not reduce access logging. The wrapper measures application handling only. It does not send network requests, batch, retry, manage an OpenTelemetry Collector or propagate context into downstream calls. For explicit trusted downstream requests and operator-only metrics, see the [development guide](guides/DEVELOPMENT.md#observe-requests). Pipe stdout to the optional [local Collector forwarder](tools/OTEL.md) for bounded batches and drop reporting. Use backpressure controls, restricted log access and retention limits suitable for the deployment.

[OWASP REST guidance](https://cheatsheetseries.owasp.org/cheatsheets/REST_Security_Cheat_Sheet.html), [OWASP logging guidance](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html), [W3C Trace Context](https://www.w3.org/TR/trace-context/), [OTLP encoding](https://opentelemetry.io/docs/specs/otlp/) and [HTTP span conventions](https://opentelemetry.io/docs/specs/semconv/http/http-spans/) informed these choices.

## Optional buffered delivery

[The native worker example](examples/sample/transport/buffered.blood) supplies PoolTasks and calls `bloodline.serve_async` in place of `http.serve` and Observe. Use this on native targets with a worker available. The example exports every span for testing. Keep the default sampling policy for a lower volume. Only sanitized records enter the 1,024-slot queue. On saturation the newest access event and its possible span are dropped together. The request still gets its ID. Serialization and normal writes happen on the worker. Entropy diagnostics remain synchronous.

Use `serve_async_counted` to inspect queue losses during service through an application-owned counter. On listener return or error the server closes the queue, joins the worker and reports any overflow count to stderr. A stalled sink can delay that join. Abrupt termination can lose queued events and the drop count. Neither delivery mode is a durable audit log.

## Schema exposure

Pair disables public documentation by default. Passing true as the third argument reserves GET /openapi.json and publicly lists the mounted paths and validation metadata. Use only where disclosure is intended. The document route is not a side door: application checks run before it, its reply is marked no-store, and a strict site has to opt in with `Strict.allow_docs` or declare `GET /openapi.json` in its own allowlist. The guard marker describes registration and provides no authentication. Custom guard logic, validation callbacks, response shapes and fault mappers require separate documentation.

## Uploads and browser sessions

See [file handling and sessions](guides/FILES.md) for the multipart subset, private storage requirements, streaming listener limits, signed cookie policy, CSRF checks and revocation responsibilities.


## Explicit policies

The [starter](tools/skills/bloodline/assets/starter/api/main.blood) uses `locked` so registration accepts only the health endpoint without an explicit verifier. `secure` supports additional reviewed declarations. A request check used for validation or telemetry does not make a public route private. Guard implementation and resource authorization remain the application's responsibility.

### Cross-origin requests

CORS is opt-in. Install [Allowed](bloodline/security/origin.blood) once around the application and list exact HTTP or HTTPS origins. Use lowercase hosts and explicit ports where needed. Sessions use the same origin syntax. Wildcards, user information, encoded hostnames and invalid ports are refused at construction. List individual request headers and enable credentials only when required. See the [starter playground](tools/skills/bloodline/assets/starter/api/playground.blood).

An OPTIONS request with a preflight marker must supply one allowed Origin, one listed method and only listed request headers. The requested header list is limited to 32 names and 512 bytes. An invalid preflight returns an empty 204 with no grant before routing. OPTIONS without preflight markers still reaches the application.

On ordinary replies, conflicting or repeated origin grants from hooks suppress the grant. An inner response cannot enable credentials when the policy disables them. Keep authorization and CSRF checks in place. CORS controls what a browser can read, and an ordinary request can still reach a handler.

### Quotas and deadlines

The [quota example](examples/sample/features/quota.blood) uses the verified context as its subject and returns a bounded retry interval on 429. Deadlines need explicit checks before work and during long operations.
