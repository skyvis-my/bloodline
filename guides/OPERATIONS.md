# Run the catalog

The [catalog](../examples/sample/catalog.blood) is a stateless reference application. It returns one example item. POST validates input and returns a preview with status 201. No changes survive the request. All its worker routes are public on loopback. Keep the workers in a private network namespace.

## Try a request

Use Blood 0.0.28 in the checkout. The development server compiles edited sources before stopping the previous process. Invalid edits leave the previous binary running. A successful build restarts the process and clears in-memory state.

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

[Lookup and Create](../bloodline/contracts/resources.blood) receive the same verified context as other handlers. Implement `Lookup<C,T>.find` to return a typed object or a fault. Register it on a path containing one positive integer `{id}` using `.lookup<C,T,H>()`. The adapter declares the path constraint and writes 200 JSON. To accept an object use `.create_json<C,B,T,H>(shape)`. This sets the input contract, decodes B, calls the handler and writes 201 JSON. Declare output shapes with `.contract(...)` before the adapter. Keep each input declaration in one place.

For collections, authorize and filter by tenant before slicing. `page_window(req)` accepts an offset and a limit from 1 to 100 with a default of 20. The window's end saturates on overflow and next returns no offset after the final page. An absent route returns 404. A bad parameter after authorization returns 422. The [guard test](../bloodline/runtime/process_tests.blood) checks that a denied caller sees 403 before parameter validation.

### Borrowed JSON and static handlers

Use [`json_bytes(req)`](../bloodline/http/borrow.blood) to read a validated JSON slice for the lifetime of the request. Pass it to `std.json.Pull` to inspect fields without building a model. The parser checks UTF-8, nesting, trailing input and duplicate decoded keys. Plain strings borrow the request. Escaped keys can use scratch space. Objects with more than 16 fields or matching key fingerprints fall back to exact document validation. The [allocation test](../bloodline/http/borrow_tests.blood) covers unescaped text including Unicode. Typed decoding still owns model strings and HTTP responses still own their output.

The [catalog](../examples/sample/catalog.blood) specializes `Pair.handle_static<Public, Catalog>` with a [StaticRoutes](../bloodline/routing/static_routes.blood) implementation. The compiler can call each selected writer directly. The HTTP router still matches paths at runtime. Use `RouteName.matches` to check the method and pattern together. The feature-local index changes when routes are reordered. Return `.None` on a mismatch to use the registered writer. Guards and input checks run before selection. Hooks and output validation run afterward. Routes with scoped checks keep their regular dispatch path.

Implement `StaticRoutes.select_validated` to receive the numeric capture when the contract validates exactly one integer path argument. The catalog uses `crud_select` to match a method and pattern, pass the checked ID to `lookup_id`, and fall back to the registered writer for other routes. Existing tables can keep implementing `select`. For typed client responses, `reply.decode<T>(contract)` checks the declared output shape before decoding. Failures return a structured `Problem`.

### Coming from another framework

| Starting point | Bloodline equivalent | Porting detail |
| --- | --- | --- |
| ASP.NET Core Minimal API `MapGet` | `feature.get("/{id}").lookup<C,T,H>()` | Supply the verified context and select the adapter explicitly. |
| Go ServeMux `GET /items/{id}` | `feature.get("/{id}").write(handler)` | Use `number(req, "id")` for a named numeric capture. |
| Rust Axum `Json<T>` | `body<T>(req)` or `create_json` | Declare shape bounds to generate input constraints and reject unknown fields. |

## Background work and state changes

[Jobs](../extensions/jobs/jobs.blood) uses a bounded channel. A producer handles a rejected offer immediately. A scoped PoolTasks worker runs the callback, then drains accepted jobs when the producer closes the queue. Join before releasing it. The [worker test](../extensions/jobs/jobs_tests.blood) exercises full and closed queues. Callbacks have no ambient services.

[Process](../bloodline/runtime/process.blood) owns one state, tenant and revision. Pass authenticated tenant and actor IDs, a permission function and an allowed transition function. Denial precedes the revision check. Only a successful application emits a Change containing numeric audit fields. Send this to an application-chosen sink. Finish consumes the machine. Use a single writer. Neither queues nor transitions provide durable delivery or synchronization across replicas.

## Operation audit events

Use `.audit("orders.create")` on a route chain before binding its handler. Choose a fixed operation name using 1–64 ASCII letters, digits, underscores, hyphens or periods. To emit events, capture the route inventory from the same site you serve and provide `AuditOperations` outside its `http.App` layer.

```blood
layer AuditToStderr: bloodline.OperationAuditSink needs { std.sys.Stdio } {
    fn record(event: bloodline.OperationAuditEvent) {
        std.sys.Stdio.eprintln(std.json.encode(event))
    }
}

// Inside main, using application-supplied verify and create_order functions.
let orders = bloodline.guarded<bloodline.Public>("orders", "", verify)
    .post("/orders").audit("orders.create").handle(create_order)
let site = bloodline.single(move orders)
let audit = site.route_inventory()
provide { bloodline.Serve(move site), AuditToStderr, bloodline.AuditOperations(move audit) } {
    bloodline.serve_auto(18670)?
}
```

The sink gets one event per marked request that reaches the layer and produces a response. Each event contains the declared operation and route pattern, the HTTP method and the final status. Statuses 401 and 403 produce `Denied`. Other statuses at or above 400 produce `Error`. Lower statuses produce `Success`. The event carries no request headers, concrete paths, query values, request or response bodies, or actor identifiers. Without the layer, the declaration adds no sink calls. For a custom mounted app, pass `app.route_inventory()` in its original registration order.

The sink runs synchronously. Keep its work bounded. These events describe HTTP outcomes. Use Critical's transaction journal for durable business records and commit confirmation.

## Request admission

Run `blood run sample.managed.main` and inspect `http://127.0.0.1:18643/metrics`.
The [managed sample](../examples/sample/transport/managed.blood) pairs `Controlled(pool)` with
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
The [upload sample](../examples/sample/transport/concurrent.blood) chooses up to four workers with
`recommended_workers`. Lower `PoolOptions.max_buffered_bytes` to constrain
simultaneous upload readers.

The metrics endpoint reports the sampled connection limit, pressure ratio,
live request count, refusals, queue depth and windowed p99 and p99.9 handler
time. Client-side latency also includes sockets, queuing and response writes.
Keep operational metrics on a private listener.

For application spans see the [asynchronous Blood writer](../examples/sample/transport/queued.blood) and [OTLP forwarder](../tools/OTEL.md). The forwarder sends batches to a local collector. Configure any external exporter at the collector.

## Distroless Docker sample

The [Compose sample](../examples/docker/compose.yaml) runs a private catalog worker with no published port. Run these commands from the repository root with Docker Compose v2 or later. The test creates and removes its own Compose project. A temporary client shares only the worker's network namespace.

```sh
docker compose -f examples/docker/compose.yaml build
sh tests/catalog/catalog_container.sh
```

To leave a worker running, use `docker compose -f examples/docker/compose.yaml up -d --no-build`. Get the container ID with `docker compose -f examples/docker/compose.yaml ps -q catalog`. A client in its network namespace can reach `http://127.0.0.1:18670/health/ready`. Stop it with `docker compose -f examples/docker/compose.yaml down`.

The [multi-stage build](../examples/docker/Catalog.Dockerfile) verifies Blood, caches locked dependencies separately from source edits and strips the release binary. The digest-pinned distroless Debian runtime provides libc. It contains no shell, compiler or package manager. The process runs as UID and GID 65532. Compose drops all capabilities, prevents privilege escalation and mounts a read-only root. It limits the worker to one CPU, 16 processes, 8,448 file descriptors and 32 MiB by default with no extra swap. These limits apply to this sample. A different application needs its own load test and memory budget.

| Worker limit | Behavior |
|---|---|
| 1,024 body bytes per route, 8,192 chunked wire bytes | Return 413 for oversized input. This tightens the previous GET and health allowance of 65,536 bytes. |
| 16,384 request head bytes, 64 headers | Refuse excessive headers with 431 or an excessive target with 414. |
| 512 simultaneous connections by default | Close excess connections before allocating another handler. |
| 2 seconds without read progress, 10 seconds total read, 5 seconds write | Reclaim stalled connections. |
| 3 seconds of drain time | SIGTERM stops acceptance and allows active requests to finish within the grace period. |

### Parallel HTTP workers

For a stateless API, [serve_parallel](../bloodline/runtime/concurrency/parallel.blood) runs independent HTTP reactors on one listener. Each connection stays on the worker that accepted it. Start with two workers and compare throughput, CPU, memory and tail latency against one worker at the same connection count. A client with one persistent connection uses one worker.

The [local fixture](../examples/sample/fixture.blood) uses one worker by default. To try two on loopback port 18481, run the following from the repository root. The fixture uses a demo identity and is only for local testing.

```sh
blood build sample.fixture.main --release -o bin/fixture
bin/fixture 2
```

Provide `std.tasks.PoolTasks` and a `bloodline.WorkerFactory` layer. Build the same routes inside each worker, pass the borrowed listener and settings to `http.serve_on`, and return `stop.tick()` from the tick callback. A worker that returns or fails asks its peers to drain. A supervisor can call `stop.stop()` on the same handle. The parallel helper does not install signal handlers. Keep `serve_managed` for automatic signal handling, pressure control and readiness.

Choose 1 to 63 workers and a total `max_conns` at least as large as the worker count. The helper divides that ceiling among workers, pausing accepts at each worker’s share so its peers can accept pending connections. It caps the tick interval at 50 ms for shutdown. Apply a static connection budget before serving if required. Account for per-worker app instances and reactor buffers. Independent in-memory sessions, replay stores and revision gates do not coordinate across workers. Keep stateful routes on one worker unless their backing store supports shared atomic operations.

### Sizing connections

Bloodline's [ConnectionBudget](../bloodline/runtime/limits/capacity.blood) sets a hard ceiling at startup. The listener adjusts admission below that ceiling as memory usage changes. The generated starter, `serve_pair`, `serve_pair_draining`, `serve_managed`, `serve_async` and `serve_async_counted` use this automatically. These listeners now need `std.sys.Fs`, supplied by `std.sys.Host`. Restart after changing resource limits. Direct calls to `http.serve` retain the HTTP package defaults.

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

The [connection gate](../bloodline/runtime/limits/adaptive.blood) samples process resident memory and the current usage of each visible, limited Linux cgroup roughly every 250 ms. It uses the highest percentage of the corresponding budget. Shared usage includes other processes and charged file cache. Missing readings are skipped. If none are available the limit stays unchanged.

| Memory usage | New connection policy |
|---|---|
| At least 90% | Pause admission. |
| 75% to below 90% | Reduce to at most half the startup ceiling. |
| 65% to below 75% | Hold the current limit. |
| Below 65% | Restore one sixteenth of the ceiling per sample, at least one slot. |

Excess sockets close before HTTP parsing. Clients may see a disconnect. Existing requests and keep-alive connections continue under the usual timeouts. This control cannot prevent a single request or another process from exhausting memory between samples. Keep body limits, request admission and container limits in place. If the worker stays above 90% even when idle, investigate its baseline memory and shared cgroup before raising the budget.

Adaptive listeners use the poll reactor so all accepted sockets pass through the gate. Set `ConnectionBudget { adaptive: false }` to keep startup sizing alone and allow native reactor selection. For a custom listener, `budget.apply` configures the ceiling and timer. Follow the [catalog](../examples/sample/catalog.blood) to install `AdaptiveNet`, call `gate.refresh(ms)` on ticks and release the gate at shutdown. Use `gate.limit()` to read the current admission limit.

### Docker memory budget

Compose sets the container limit with `CATALOG_MEMORY_MIB` (32 to 512). The catalog reads that limit directly from Linux. Its small buffers allow 16 connections per MiB. Set `CATALOG_MAX_CONNECTIONS` for a lower cap. A zero cap or one above the memory budget prevents startup.

Allow 1,024 simultaneous connections with 64 MiB.

```sh
CATALOG_MEMORY_MIB=64 docker compose -f examples/docker/compose.yaml up -d --build
```

Exercise the selected limit in a temporary container.

```sh
CATALOG_MEMORY_MIB=64 sh tests/catalog/catalog_container.sh
```

An ARM64 Linux Docker run on December 28, 2026 measured the following cgroup v2 memory peaks. The worker detected each memory limit at startup. The client ran in a separate container. Each partial request held about 15 KB of headers. The test measures simultaneous connections. It does not measure throughput.

| Memory limit | Connections | Peak memory |
|---:|---:|---:|
| 32 MiB | 512 | 15.2 MiB |
| 64 MiB | 1,024 | 22.8 MiB |
| 128 MiB | 2,048 | 44.6 MiB |
| 256 MiB | 4,096 | 84.9 MiB |
| 512 MiB | 8,192 | 167.1 MiB |

The [container recovery test](../tests/catalog/catalog_container.sh) fills all but one slot with partial requests, checks readiness, waits for reclamation, saturates connection slots and checks a subsequent POST. The harness checks for restarts, OOM termination and shutdown errors. Compose allows three restarts on failure. A memory limit alone can still cause an OOM kill. Watch memory usage and rejection counts under representative traffic.

## Release checks

Use the [short mixed benchmark](../bench/catalog/tail/README.md) to check per-route p99 and p99.9 alongside unexpected statuses and transport failures. Run `sh tests/runtime/graceful.sh` to exercise SIGTERM on the managed sample. The standard verification suite runs the same drain check.

Run `sh tests/qualification.sh` from the root with Blood and wrk installed. It checks the reviewed catalog schema, failed and successful edits, allocation counts, RSS, p99 and throughput. The default throughput and latency budgets catch severe failures on shared runners. Set tighter values on controlled hardware. Inspect the recorded intervals in the [performance dashboard](https://skyvis-my.github.io/bloodline/history.html). Add `--baseline previous.jsonl --tolerance 0.20` to compare median throughput, p99 and RSS with a matching local run. The comparison fails on a regression above 20% in any metric.

```sh
blood build --release sample.user_allocations.main -o bin/alloc
blood run tools/qualify_http.blood -- bin/catalog bin/alloc bin/day.jsonl --seconds 86400 --interval 60
```

This command generates continuous loopback load for a day. Reserve the machine and port 18672 for the allocation probe. The load test selects a free loopback port. Keep the JSONL output. RSS is a snapshot at the end of each interval. The allocation probe measures only the application call for a fixed POST with a 1,000-byte name. Its budget is two allocations and 2,200 bytes. A shorter smoke run does not qualify a day-long soak.

## Compatibility and roadmap

The [Linux workflow](../.github/workflows/catalog.yml) targets x86-64 and ARM64. The [benchmark history](../bench/net11-matrix/RESULTS.md) records one M4 Pro comparison. [Earlier results](../bench/comparison/README.md) used a different workload. Avoid treating those as a time series. Before a stable release, reproduce the gates on both Linux targets, run the day-long workload, review compatibility changes and publish a supported-version policy. The current build remains experimental.
