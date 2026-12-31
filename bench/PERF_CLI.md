# Performance qualification CLI

Run the HTTP benchmark on a quiet machine with the checkout's pinned Blood
toolchain, `wrk` and `ps`. Run each revision serially on the same host. The
command builds temporary release binaries and uses loopback listeners only.
Keep port 18672 free for the instrumented echo fixture. Use a new evidence
file under an existing directory.

```sh
./bloodline-cli perf benchmark http bench/local/candidate.json
./bloodline-cli perf explain bench/local/candidate.json
./bloodline-cli perf verify bench/local/candidate.json
./bloodline-cli perf compare bench/local/baseline.json bench/local/candidate.json
```

The catalog benchmark sends `GET /items/42` in three five-second windows with
two threads and 32 connections. It uses the [HTTP qualification harness](../tools/qualify_http.blood)
for socket and HTTP errors reported by wrk, a status and exact JSON value probe
after each window, and four instrumented POST echo checks. The echo gate runs
first. The harness samples server RSS after each window and reports the last
of the four echo measurements after all four pass.

Profile v2 uses a dedicated typed echo fixture that requires a 1,000-byte name.
This keeps the allocation workload fixed while the public sample limits names to
120 characters. The CLI still reads v1 evidence but rejects comparisons between
profiles. Measure both revisions with the same fixture and driver.

| Metric | Default limit |
| --- | ---: |
| Median requests per second | ≥ 10,000 |
| Worst window p99 | ≤ 50 ms |
| Highest sampled RSS | ≤ 32 MiB |
| Allocations per instrumented echo | ≤ 2 |
| Allocated bytes per instrumented echo | ≤ 2,200 |

The evidence file records the workload profile, host and tool versions, the
echo measurement and all three interval records. The benchmark writes evidence
after the harness completes, including when an HTTP budget fails. A build,
allocation precheck or harness error stops before evidence is written.

Comparison requires matching profiles, recorded host and tool versions. It
checks absolute candidate budgets and applies a 20% regression allowance per
metric. Use `--tolerance PERCENT` to choose an integer from 0 to 99. Read the
individual intervals with `perf explain` and repeat trials when the difference
is close to normal run-to-run variation. The profile measures a local catalog
route and an instrumented typed echo.

Verification and comparison return status 1 on a budget miss and 2 for
unreadable, invalid or incompatible evidence. Explain prints the same budget
results for inspection. Missing benchmark tools return status 3.

`bloodline-cli perf benchmark db` uses the existing isolated PostgreSQL
workload runner. Use `--dry-run` to view either benchmark plan.

## Isolating routing and dispatch

Use the [catalog microbenchmark](../examples/sample/benchmarks/catalog_micro.blood)
to measure work inside the process. The first six cases use the catalog's
static route table. The other three use heap-backed guard contexts to measure
direct, checked and nested requests.

```sh
mkdir -p bench/local
run=$(mktemp -d "$PWD/bench/local/catalog.XXXXXXXX")
blood build sample.catalog_micro.main --release -o "$run/catalog"
"$run/catalog" > "$run/timings.tsv"
```

Each case checks the response and warms up once. The five measured batches
each run 100,000 requests through `http.dispatch`, including route matching
and response policy. Divide each row's time, heap allocations and bytes by
its request count. HTTP parsing, wire serialization and sockets are excluded.
Use the same fixture on both revisions and alternate which build runs first.
Use the loopback qualification above to assess end-to-end throughput.

Run the focused CLI regression suite from the checkout with
`blood run tests/cli/perf_test.blood`.
