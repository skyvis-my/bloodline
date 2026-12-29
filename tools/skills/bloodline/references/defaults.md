# Defaults and observability

A typed guard proves the handler receives the correct context type. The guard implementation establishes identity and the application checks resource access. When the identity provider is absent, preserve a denied outcome. Keep fake identities in tests. Verify that malformed input cannot cause an unauthorized handler to run.

A feature starts with a 65,536-byte request cap. Set `feature.limit_body(bytes)` before mounting. The HTTP server may reject a body before invoking Bloodline. Exercise the actual listener for transport limits. In-memory tests cover application policy.

Check for nosniff on application replies, no-store on guarded and error replies, and one effective header after conflicting hooks. Do not claim these headers or an access event for a transport-level 413.

Wrap the outermost application with `bloodline.Observe(bloodline.Telemetry { service: "projects" })` in the host provide block. Observe is explicit in consumer apps and enabled in the starter. JSON access events go to stderr. X-Request-Id matches the generated span ID. Log only the matched template, method, status, clocks and IDs. Keep path values, query strings, headers, identity fields, bodies and exception details out of event data.

- With default settings the process starts a fresh trace and emits no spans. Enable `trust_parent` only behind a trusted trace-context boundary.
- `otlp_stdout: true` reserves stdout for newline-delimited OTLP JSON. Sampling defaults to approximately 1 percent plus all application 5xx. `span_percent: 0` retains 5xx. Sampling leaves access logs unchanged.
- Verify correlation and omissions with synthetic markers on success, denial and unmatched paths. Account for synchronous writes. File output alone does not establish delivery to a collector.

In the Bloodline checkout consult SECURITY.md and `sh bench/dx/bench.sh verify` for the live contract.

With 0.3, a native app can provide std.tasks.PoolTasks and call bloodline.serve_async(port, config) instead of installing Observe and calling http.serve. Use one delivery path. Expect dropped events under pressure and drain on normal listener return only. Review SECURITY.md for limits and the sample.buffered entry point for wiring.
