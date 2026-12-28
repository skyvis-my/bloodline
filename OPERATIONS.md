# Run the catalog

The [catalog](sample/catalog.blood) is a stateless reference application. It returns one example item. POST validates input and returns a preview with status 201. No changes survive the request. All its worker routes are public on loopback. Keep the workers in a private network namespace when using the optional gateway.

## Try a request

Use Blood 0.0.25 in the checkout. The development server compiles edited sources before stopping the previous process. Invalid edits leave the previous binary running. A successful build restarts the process and clears in-memory state.

```sh
blood pkg fetch
python3 tools/reload.py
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

[Lookup and Create](bloodline/resources.blood) receive the same verified context as other handlers. Implement `Lookup<C,T>.find` to return a typed object or a fault. Register it on a path containing one positive integer `{id}` using `.lookup<C,T,H>()`. The adapter declares the path constraint and writes 200 JSON. To accept an object use `.create_json<C,B,T,H>(shape)`. This sets the input contract, decodes B, calls the handler and writes 201 JSON. Declare output shapes with `.contract(...)` before the adapter. Keep each input declaration in one place.

For collections, authorize and filter by tenant before slicing. `page_window(req)` accepts an offset and a limit from 1 to 100 with a default of 20. The window's end saturates on overflow and next returns no offset after the final page. An absent route returns 404. A bad parameter after authorization returns 422. The [guard test](bloodline/process_tests.blood) checks that a denied caller sees 403 before parameter validation.

### Borrowed JSON and static handlers

Use [`json_bytes(req)`](bloodline/borrow.blood) to read a validated JSON slice for the lifetime of the request. Pass it to `std.json.Pull` to inspect fields without building a model. The parser checks UTF-8, nesting, trailing input and duplicate decoded keys. Plain strings borrow the request. Escaped keys can use scratch space. Objects with more than 16 fields or matching key fingerprints fall back to exact document validation. The [allocation test](bloodline/borrow_tests.blood) covers unescaped text including Unicode. Typed decoding still owns model strings and HTTP responses still own their output.

The [catalog](sample/catalog.blood) specializes `Pair.handle_static<Public, Catalog>` with a [StaticRoutes](bloodline/static_routes.blood) implementation. The compiler can call each selected writer directly. The HTTP router still matches paths at runtime. Keep index, registered method and pattern together in each branch. Return `.None` on a mismatch to use the registered writer. Guards and input checks run before selection. Hooks and output validation run afterward. Routes with scoped checks keep their regular dispatch path.

### Coming from another framework

| Starting point | Bloodline equivalent | Porting detail |
| --- | --- | --- |
| ASP.NET Core Minimal API `MapGet` | `feature.get("/{id}").lookup<C,T,H>()` | Supply the verified context and select the adapter explicitly. |
| Go ServeMux `GET /items/{id}` | `feature.get("/{id}").write(handler)` | Use `number(req, "id")` for a named numeric capture. |
| Rust Axum `Json<T>` | `body<T>(req)` or `create_json` | Declare shape bounds to generate input constraints and reject unknown fields. |

## Background work and state changes

[Jobs](bloodline/jobs.blood) uses a bounded channel. A producer handles a rejected offer immediately. A scoped PoolTasks worker runs the callback, then drains accepted jobs when the producer closes the queue. Join before releasing it. The [worker test](bloodline/jobs_tests.blood) exercises full and closed queues. Callbacks have no ambient services.

[Process](bloodline/process.blood) owns one state, tenant and revision. Pass authenticated tenant and actor IDs, a permission function and an allowed transition function. Denial precedes the revision check. Only a successful application emits a Change containing numeric audit fields. Send this to an application-chosen sink. Finish consumes the machine. Use a single writer. Neither queues nor transitions provide durable delivery or synchronization across replicas.

## Optional gateway

The [Go gateway](deploy/edge/main.go) is separate from the Blood executable. It distributes requests round-robin across ready workers, reuses buffers and connections, and applies one admission limit and one per-second tenant quota across those workers. By default each gateway instance has independent counters. Keep stateful operations on one authority. Shared quotas are optional. No worker state or replay history is shared.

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

The gateway is intended for small JSON requests with a known length up to 64 KiB. It excludes upgrades and streaming bodies. Keep /metrics and /health/live and /health/ready private at the ingress. A worker must pass /health/ready. Three upstream failures open its circuit for five seconds. An active probe restores eligibility. SIGTERM stops admission and drains active requests within the configured grace. Terminate TLS at a trusted ingress. The [container recipe](deploy/Catalog.Dockerfile) builds a loopback worker for a shared network namespace. A standalone published Docker port cannot reach a loopback-only process.

## Shared quotas and telemetry

To share a tenant limit across gateways, run the same edge binary as a single quota authority with BLOODLINE_QUOTA_LISTEN set to a private host and port, BLOODLINE_TENANT set to the tenant and BLOODLINE_PER_SECOND set to its budget. On each gateway, set BLOODLINE_QUOTA_URL to that HTTPS origin without a trailing slash. Set BLOODLINE_QUOTA_CA, BLOODLINE_QUOTA_CERT and BLOODLINE_QUOTA_KEY to PEM files on both sides. Use a dedicated CA per trust boundary with a server certificate matching the authority hostname and separate client certificates issued only to trusted gateways.

The authority uses TLS 1.3 and requires a verified client certificate. It grants one reservation per request. HTTP 429 signals a full window. An unreachable authority causes HTTP 503. The in-memory counter resets when the authority restarts. Running independent copies would multiply the allowance. The [integration test](tests/quotas.py) generates temporary test certificates, starts two gateways and checks the shared limit, reset and failure behavior.

The gateway exposes aggregate Prometheus counters and an in-flight gauge on its loopback metrics endpoint. For application spans see the [asynchronous Blood writer](sample/queued.blood) and [OTLP forwarder](tools/OTEL.md). The forwarder sends batches to a local collector. Configure any external exporter at the collector.

## Release checks

Build the private worker with `docker build -f deploy/Catalog.Dockerfile -t bloodline-catalog .` and run `sh tests/catalog_container.sh`. The smoke test uses an isolated network namespace and checks GET and POST as the unprivileged runtime user.

Run `sh tests/qualification.sh` from the root with Blood, Go, Python 3, OpenSSL and wrk installed. It checks the reviewed catalog schema, race tests, two-worker outage and recovery, failed and successful edits, allocation counts, RSS, p99 and throughput. The default throughput and latency budgets catch severe failures on shared runners. Set tighter values on controlled hardware. Inspect the recorded intervals in the [performance dashboard](https://skyvis-my.github.io/bloodline/history.html). Add `--baseline previous.jsonl --tolerance 0.20` to compare median throughput, p99 and RSS with a matching local run. The comparison fails on a regression above 20% in any metric.

```sh
blood build --release sample.user_allocations.main -o bin/alloc
python3 tools/qualify_http.py bin/catalog bin/alloc bin/day.jsonl --seconds 86400 --interval 60
```

This command generates continuous loopback load for a day. Reserve the machine and ports 18670 and 18672. Keep the JSONL output. RSS is a snapshot at the end of each interval. The allocation probe measures only the application call for a fixed POST with a 1,000-byte name. Its budget is two allocations and 2,200 bytes. A shorter smoke run does not qualify a day-long soak.

## Compatibility and roadmap

The [Linux workflow](.github/workflows/catalog.yml) targets x86-64 and ARM64. The [benchmark history](bench/net11-matrix/RESULTS.md) records one M4 Pro comparison. [Earlier results](bench/comparison/README.md) used a different workload. Avoid treating those as a time series. Before a stable release, reproduce the gates on both Linux targets, run the day-long workload, review compatibility changes and publish a supported-version policy. The current build remains experimental.
