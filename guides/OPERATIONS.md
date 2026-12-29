# Run the catalog

The [catalog](../sample/catalog.blood) is a stateless reference application. It returns one example item. POST validates input and returns a preview with status 201. No changes survive the request. All its worker routes are public on loopback. Keep the workers in a private network namespace when using the optional gateway.

## Try a request

Use Blood 0.0.25 in the checkout. The development server compiles edited sources before stopping the previous process. Invalid edits leave the previous binary running. A successful build restarts the process and clears in-memory state.

```sh
blood pkg fetch
blood run tools/reload.blood
```

From a second terminal, exercise a lookup, a page, an accepted draft and a rejected draft.

```sh
curl -i http://127.0.0.1:18670/items/42
curl -i 'http://127.0.0.1:18670/items?offset=0&limit=1'
curl -i -H 'Content-Type: application/json' -d '{"name":"Ada"}' http://127.0.0.1:18670/items
curl -i -H 'Content-Type: application/json' -d '{"name":""}' http://127.0.0.1:18670/items
```

Expect 200, 200, 201 and 422 respectively. Stop the development server before starting the worker example. [Explore the contract](https://skyvis-my.github.io/bloodline/explorer.html) or export a fresh copy with `blood run sample.catalog_contract.main > catalog.json`. The explorer reads local JSON, lists operations and shows inline schemas. It does not resolve external references or send requests.

## Typed resources

[Lookup and Create](../bloodline/resources.blood) receive the same verified context as other handlers. Implement `Lookup<C,T>.find` to return a typed object or a fault. Register it on a path containing one positive integer `{id}` using `.lookup<C,T,H>()`. The adapter declares the path constraint and writes 200 JSON. To accept an object use `.create_json<C,B,T,H>(shape)`. This sets the input contract, decodes B, calls the handler and writes 201 JSON. Declare output shapes with `.contract(...)` before the adapter. Keep each input declaration in one place.

For collections, authorize and filter by tenant before slicing. `page_window(req)` accepts an offset and a limit from 1 to 100 with a default of 20. The window's end saturates on overflow and next returns no offset after the final page. An absent route returns 404. A bad parameter after authorization returns 422. The [guard test](../bloodline/process_tests.blood) checks that a denied caller sees 403 before parameter validation.

### Borrowed JSON and static handlers

Use [`json_bytes(req)`](../bloodline/borrow.blood) to read a validated JSON slice for the lifetime of the request. Pass it to `std.json.Pull` to inspect fields without building a model. The parser checks UTF-8, nesting, trailing input and duplicate decoded keys. Plain strings borrow the request. Escaped keys can use scratch space. Objects with more than 16 fields or matching key fingerprints fall back to exact document validation. The [allocation test](../bloodline/borrow_tests.blood) covers unescaped text including Unicode. Typed decoding still owns model strings and HTTP responses still own their output.

The [catalog](../sample/catalog.blood) specializes `Pair.handle_static<Public, Catalog>` with a [StaticRoutes](../bloodline/routing/static_routes.blood) implementation. The compiler can call each selected writer directly. The HTTP router still matches paths at runtime. Use `RouteName.matches` to check the method and pattern together. The feature-local index changes when routes are reordered. Return `.None` on a mismatch to use the registered writer. Guards and input checks run before selection. Hooks and output validation run afterward. Routes with scoped checks keep their regular dispatch path.

Implement `StaticRoutes.select_validated` to receive the numeric capture when the contract validates exactly one integer path argument. The catalog uses `crud_select` to match a method and pattern, pass the checked ID to `lookup_id`, and fall back to the registered writer for other routes. Existing tables can keep implementing `select`. For typed client responses, `reply.decode<T>(contract)` checks the declared output shape before decoding. Failures return a structured `Problem`.

### Coming from another framework

| Starting point | Bloodline equivalent | Porting detail |
| --- | --- | --- |
| ASP.NET Core Minimal API `MapGet` | `feature.get("/{id}").lookup<C,T,H>()` | Supply the verified context and select the adapter explicitly. |
| Go ServeMux `GET /items/{id}` | `feature.get("/{id}").write(handler)` | Use `number(req, "id")` for a named numeric capture. |
| Rust Axum `Json<T>` | `body<T>(req)` or `create_json` | Declare shape bounds to generate input constraints and reject unknown fields. |

## Background work and state changes

[Jobs](../bloodline/jobs.blood) uses a bounded channel. A producer handles a rejected offer immediately. A scoped PoolTasks worker runs the callback, then drains accepted jobs when the producer closes the queue. Join before releasing it. The [worker test](../bloodline/jobs_tests.blood) exercises full and closed queues. Callbacks have no ambient services.

[Process](../bloodline/process.blood) owns one state, tenant and revision. Pass authenticated tenant and actor IDs, a permission function and an allowed transition function. Denial precedes the revision check. Only a successful application emits a Change containing numeric audit fields. Send this to an application-chosen sink. Finish consumes the machine. Use a single writer. Neither queues nor transitions provide durable delivery or synchronization across replicas.

## Request admission

Run `blood run sample.managed.main` and inspect `http://127.0.0.1:18643/metrics`.
The [managed sample](../sample/managed.blood) pairs `Controlled(pool)` with
`AdaptRequests(pool)`. Use the same `RequestControl` for both layers. The
first enforces the current limit and records handler time. The second samples
from the managed reactor at most once every 250 ms. It considers Linux reactor
CPU usage, memory pressure, tick delay, pending work and p99 handler latency.
The CPU signal uses the current thread's scheduler accounting and a fractional
CPU quota when available at the cgroup root. Missing CPU readings contribute
zero. Connection admission remains independent.

The synchronous layer returns 503 and Retry-After when full. It never waits
on the event loop or interrupts an admitted handler. Put probes outside this
layer. Use separate workers for blocking or CPU-heavy handlers. A request
deadline only stops downstream work that checks it. Convert a handler deadline
with `deadline.budget()`, share or narrow it for children and release each
handle. Call `budget.disconnect()` when your transport detects a disconnect.
The synchronous HTTP handler has no automatic peer-disconnect callback.

For worker queues use `Pressure.enter_at` with a deadline, `resume_at` and
`cancel_at` with the same monotonic clock. Pair every running ticket with
`leave`. Keep queue sizes small. `Reserve` accounts for declared bytes across
responses, uploads, parked work and jobs. Acquire before allocating and release
after the last use. Application allocations outside a reservation still count
toward process memory. `Jobs.bounded` limits queued and running payloads.
The [upload sample](../sample/concurrent.blood) chooses up to four workers with
`recommended_workers`. Lower `PoolOptions.max_buffered_bytes` to constrain
simultaneous upload readers.

The metrics endpoint reports the sampled connection limit, pressure ratio,
live request count, refusals, queue depth and windowed p99 and p99.9 handler
time. Client-side latency also includes sockets, queuing and response writes.
Keep operational metrics on a private listener.

## Optional gateway


The [Go gateway](../deploy/edge/main.go) is separate from the Blood executable. It selects the ready worker with the fewest active requests and rotates ties, reuses buffers and connections, and applies one admission limit and one per-second tenant quota across those workers. By default each gateway instance has independent counters. Keep stateful operations on one authority. Shared quotas are optional. No worker state or replay history is shared.

Build with Go 1.27.5 and run each worker in its own terminal. The last command starts the gateway in a third terminal. Supply a private file containing a randomly generated high-entropy key of 32 to 256 non-whitespace characters. Never put credentials in source control.

```sh
mkdir -p bin
blood build sample.catalog.main --release -o bin/catalog
(cd deploy/edge && go build -o ../../bin/edge .)
bin/catalog 18670
# Second terminal
bin/catalog 18671
# Third terminal
BLOODLINE_WORKERS=18670,18671 BLOODLINE_TENANT=north BLOODLINE_KEY_FILE=/run/secrets/catalog bin/edge
```

Send the key in X-Api-Key. For signed JWT access tokens configure BLOODLINE_ISSUER with an HTTPS discovery issuer and BLOODLINE_AUDIENCE with the API audience. The verifier requires a valid signed RS256 or ES256 token, matching issuer and audience, expiration, subject, tenant, token_use=access and scope catalog:access. This is a specific issuer profile. Do not send an ID token. Requests must use just one authentication method. The gateway replaces caller identity headers. Application-level resource authorization remains required. This sample contains no private data.

| Setting | Default | Meaning |
| --- | --- | --- |
| BLOODLINE_PORT | 18669 | Loopback listener |
| BLOODLINE_WORKERS | 18670 | Distinct loopback ports, up to 64 |
| BLOODLINE_TENANT | required | One tenant per gateway |
| BLOODLINE_INFLIGHT | 256 | Concurrent admission slots |
| BLOODLINE_PER_SECOND | 1000 | Fixed one-second window |
| BLOODLINE_TIMEOUT_MS | 3000 | Request deadline |
| BLOODLINE_ROUTE_LIMITS | unset | Optional path budgets, longest matching path prefix first |

The gateway is intended for small JSON requests with a known length up to 64 KiB. It excludes upgrades and streaming bodies. Keep /metrics and /health/live and /health/ready private at the ingress. A worker must pass /health/ready. Three upstream failures open its circuit for five seconds. An active probe restores eligibility. SIGTERM stops admission and drains active requests within the configured grace. Terminate TLS at a trusted ingress. The [container recipe](../deploy/Catalog.Dockerfile) builds a loopback worker for a shared network namespace. A standalone published Docker port cannot reach a loopback-only process.

For example, reserve capacity for short requests by setting the following
variables before starting the gateway.

```sh
export BLOODLINE_INFLIGHT=32
export BLOODLINE_ROUTE_LIMITS='/reports max=4,queue=8,wait=50ms,timeout=2s,body=64KiB;/ max=28'
```

The global timeout includes authentication and queue time. A route timeout can
shorten the remaining deadline. The gateway checks the 64 KiB maximum first.
The explicit root rule keeps unrelated paths out of the reports queue.
`bloodline_worker_utilization` is the fraction of configured workers handling
at least one request. An unhealthy worker must pass a probe to rejoin.
For rolling updates see the [Kubernetes sample](../deploy/kubernetes/README.md).

## Shared quotas and telemetry


To share a tenant limit across gateways, run the same edge binary as a single quota authority with BLOODLINE_QUOTA_LISTEN set to a private host and port, BLOODLINE_TENANT set to the tenant and BLOODLINE_PER_SECOND set to its budget. On each gateway, set BLOODLINE_QUOTA_URL to that HTTPS origin without a trailing slash. Set BLOODLINE_QUOTA_CA, BLOODLINE_QUOTA_CERT and BLOODLINE_QUOTA_KEY to PEM files on both sides. Use a dedicated CA per trust boundary with a server certificate matching the authority hostname and separate client certificates issued only to trusted gateways.

The authority uses TLS 1.3 and requires a verified client certificate. It grants one reservation per request. HTTP 429 signals a full window. An unreachable authority causes HTTP 503. The in-memory counter resets when the authority restarts. Running independent copies would multiply the allowance. The [integration test](../tests/qualification.sh) generates temporary test certificates, starts two gateways and checks the shared limit, reset and failure behavior.

The gateway exposes aggregate Prometheus counters and an in-flight gauge on its loopback metrics endpoint. For application spans see the [asynchronous Blood writer](../sample/queued.blood) and [OTLP forwarder](../tools/OTEL.md). The forwarder sends batches to a local collector. Configure any external exporter at the collector.

## Distroless Docker sample

The [Compose sample](../deploy/compose.yaml) runs a private catalog worker with no published port. Run these commands from the repository root with Docker Compose v2 or later. The test creates and removes its own Compose project. A temporary client shares only the worker's network namespace.

```sh
docker compose -f deploy/compose.yaml build
sh tests/catalog_container.sh
```

To leave a worker running, use `docker compose -f deploy/compose.yaml up -d --no-build`. Get the container ID with `docker compose -f deploy/compose.yaml ps -q catalog`. A client in its network namespace can reach `http://127.0.0.1:18670/health/ready`. Stop it with `docker compose -f deploy/compose.yaml down`.

The [multi-stage build](../deploy/Catalog.Dockerfile) verifies Blood, caches locked dependencies separately from source edits and strips the release binary. The digest-pinned distroless Debian runtime provides libc. It contains no shell, compiler or package manager. The process runs as UID and GID 65532. Compose drops all capabilities, prevents privilege escalation and mounts a read-only root. It limits the worker to one CPU, 16 processes, 8,448 file descriptors and 32 MiB by default with no extra swap. These limits apply to this sample. A different application needs its own load test and memory budget.

| Worker limit | Behavior |
|---|---|
| 1,024 body bytes per route, 8,192 chunked wire bytes | Return 413 for oversized input. This tightens the previous GET and health allowance of 65,536 bytes. |
| 16,384 request head bytes, 64 headers | Refuse excessive headers with 431 or an excessive target with 414. |
| 512 simultaneous connections by default | Close excess connections before allocating another handler. |
| 2 seconds without read progress, 10 seconds total read, 5 seconds write | Reclaim stalled connections. |
| 3 seconds of drain time | SIGTERM stops acceptance and allows active requests to finish within the grace period. |

### Parallel HTTP workers

For a stateless API, [serve_parallel](../bloodline/parallel.blood) runs independent HTTP reactors on one listener. Each connection stays on the worker that accepted it. Start with two workers and compare throughput, CPU, memory and tail latency against one worker at the same connection count. A client with one persistent connection uses one worker.

The [local fixture](../sample/fixture.blood) uses one worker by default. To try two on loopback port 18481, run the following from the repository root. The fixture uses a demo identity and is only for local testing.

```sh
blood build sample.fixture.main --release -o bin/fixture
bin/fixture 2
```

Provide `std.tasks.PoolTasks` and a `bloodline.WorkerFactory` layer. Build the same routes inside each worker, pass the borrowed listener and settings to `http.serve_on`, and return `stop.tick()` from the tick callback. A worker that returns or fails asks its peers to drain. A supervisor can call `stop.stop()` on the same handle. The parallel helper does not install signal handlers. Keep `serve_managed` for automatic signal handling, pressure control and readiness.

Choose 1 to 63 workers and a total `max_conns` at least as large as the worker count. The helper divides that ceiling among workers, pausing accepts at each worker’s share so its peers can accept pending connections. It caps the tick interval at 50 ms for shutdown. Apply a static connection budget before serving if required. Account for per-worker app instances and reactor buffers. Independent in-memory sessions, replay stores and revision gates do not coordinate across workers. Keep stateful routes on one worker unless their backing store supports shared atomic operations.

### Sizing connections

Bloodline's [ConnectionBudget](../bloodline/runtime/capacity.blood) sets a hard ceiling at startup. The listener adjusts admission below that ceiling as memory usage changes. The generated starter, `serve_pair`, `serve_pair_draining`, `serve_managed`, `serve_async` and `serve_async_counted` use this automatically. These listeners now need `std.sys.Fs`, supplied by `std.sys.Host`. Restart after changing resource limits. Direct calls to `http.serve` retain the HTTP package defaults.

For an installed `http.App`, call `bloodline.serve_auto(port)?`. For a custom listener, apply the budget to your own settings before binding.

```blood
let budget = bloodline.ConnectionBudget { memory_mib: .Some(64) }
let options = budget.apply(http.ServeOptions {
    config: http.Config { max_head: 16384, max_body: 1024 },
})?
```

On Linux, `bloodline.detected_memory()` returns the smallest visible host and cgroup ceiling in bytes. Bloodline checks MemAvailable and MemTotal, cgroup v2 memory.max and memory.high, and v1 memory.limit_in_bytes under the standard mounts. It checks visible parent groups too. The startup calculation does not subtract other processes' usage in a shared cgroup. Give each worker its own smaller `memory_mib` budget when sharing a limit. Without readable accounting, including on macOS, it uses the explicit budget or 32 MiB.

Automatic sizing uses up to 512 MiB and requires at least 8 MiB. Each connection costs at least 64 KiB in the calculation, increasing to fit the configured head and body limits plus 32 KiB. Raise `bytes_per_connection` for larger route overrides, response buffers or application state. A smaller `http.ServeOptions.max_conns` is preserved. When Linux exposes the soft open-file limit, Bloodline leaves 32 descriptors for other work. The budget limits admission and cannot guarantee a hard process memory ceiling.

### Live memory pressure

The [connection gate](../bloodline/adaptive.blood) samples process resident memory and the current usage of each visible, limited Linux cgroup roughly every 250 ms. It uses the highest percentage of the corresponding budget. Shared usage includes other processes and charged file cache. Missing readings are skipped. If none are available the limit stays unchanged.

| Memory usage | New connection policy |
|---|---|
| At least 90% | Pause admission. |
| 75% to below 90% | Reduce to at most half the startup ceiling. |
| 65% to below 75% | Hold the current limit. |
| Below 65% | Restore one sixteenth of the ceiling per sample, at least one slot. |

Excess sockets close before HTTP parsing. Clients may see a disconnect. Existing requests and keep-alive connections continue under the usual timeouts. This control cannot prevent a single request or another process from exhausting memory between samples. Keep body limits, request admission and container limits in place. If the worker stays above 90% even when idle, investigate its baseline memory and shared cgroup before raising the budget.

Adaptive listeners use the poll reactor so all accepted sockets pass through the gate. Set `ConnectionBudget { adaptive: false }` to keep startup sizing alone and allow native reactor selection. For a custom listener, `budget.apply` configures the ceiling and timer. Follow the [catalog](../sample/catalog.blood) to install `AdaptiveNet`, call `gate.refresh(ms)` on ticks and release the gate at shutdown. Use `gate.limit()` to read the current admission limit.

### Docker memory budget

Compose sets the container limit with `CATALOG_MEMORY_MIB` (32 to 512). The catalog reads that limit directly from Linux. Its small buffers allow 16 connections per MiB. Set `CATALOG_MAX_CONNECTIONS` for a lower cap. A zero cap or one above the memory budget prevents startup.

```sh
# Allow 1,024 simultaneous connections with 64 MiB.
CATALOG_MEMORY_MIB=64 docker compose -f deploy/compose.yaml up -d --build

# Exercise the selected limit in a temporary container.
CATALOG_MEMORY_MIB=64 sh tests/catalog_container.sh
```

An ARM64 Linux Docker run on December 28, 2026 measured the following cgroup v2 memory peaks. The worker detected each memory limit at startup. The client ran in a separate container. Each partial request held about 15 KB of headers. The test measures simultaneous connections. It does not measure throughput.

| Memory limit | Connections | Peak memory |
|---:|---:|---:|
| 32 MiB | 512 | 15.2 MiB |
| 64 MiB | 1,024 | 22.8 MiB |
| 128 MiB | 2,048 | 44.6 MiB |
| 256 MiB | 4,096 | 84.9 MiB |
| 512 MiB | 8,192 | 167.1 MiB |

The [container recovery test](../tests/catalog_container.sh) fills all but one slot with partial requests, checks readiness, waits for reclamation, saturates connection slots and checks a subsequent POST. The harness checks for restarts, OOM termination and shutdown errors. Compose allows three restarts on failure. A memory limit alone can still cause an OOM kill. Watch memory usage and rejection counts under representative traffic.

The optional gateway bounds open client connections to the configured in-flight limit plus 32, including clients still sending headers. It caps upstream response headers at 32 KiB. The separate quota service permits 256 connections. Apply separate resource budgets for these Go processes.

## Release checks

Use the [short mixed benchmark](../bench/catalog/tail/README.md) to check per-route p99 and p99.9 alongside unexpected statuses and transport failures. Run `sh tests/graceful.sh` to exercise SIGTERM on the managed sample. The standard verification suite runs the same drain check.

Run `sh tests/qualification.sh` from the root with Blood, Go, OpenSSL and wrk installed. It checks the reviewed catalog schema, race tests, two-worker outage and recovery, the shared mTLS quota, failed and successful edits, allocation counts, RSS, p99 and throughput. The default throughput and latency budgets catch severe failures on shared runners. Set tighter values on controlled hardware. Inspect the recorded intervals in the [performance dashboard](https://skyvis-my.github.io/bloodline/history.html). Add `--baseline previous.jsonl --tolerance 0.20` to compare median throughput, p99 and RSS with a matching local run. The comparison fails on a regression above 20% in any metric.

```sh
blood build --release sample.user_allocations.main -o bin/alloc
blood run tools/qualify_http.blood -- bin/catalog bin/alloc bin/day.jsonl --seconds 86400 --interval 60
```

This command generates continuous loopback load for a day. Reserve the machine and port 18672 for the allocation probe. The load test selects a free loopback port. Keep the JSONL output. RSS is a snapshot at the end of each interval. The allocation probe measures only the application call for a fixed POST with a 1,000-byte name. Its budget is two allocations and 2,200 bytes. A shorter smoke run does not qualify a day-long soak.

## Compatibility and roadmap

The [Linux workflow](../.github/workflows/catalog.yml) targets x86-64 and ARM64. The [benchmark history](../bench/net11-matrix/RESULTS.md) records one M4 Pro comparison. [Earlier results](../bench/comparison/README.md) used a different workload. Avoid treating those as a time series. Before a stable release, reproduce the gates on both Linux targets, run the day-long workload, review compatibility changes and publish a supported-version policy. The current build remains experimental.
