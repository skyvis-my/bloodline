# Short mixed catalog workload

Build and run the release catalog, then start the benchmark in another terminal.

```sh
blood build sample.catalog.main --release -o bin/catalog
bin/catalog 18670 auto 128
```

```sh
sh bench/catalog/tail/run.sh http://127.0.0.1:18670 bin/tail-trial
```

Each of six concurrent wrk processes drives one route with four persistent
connections for five seconds. Override `CONNECTIONS_PER_ROUTE` or
`SECONDS_PER_ROUTE` for shorter trials or a different load. Use a fresh
output directory for each run. The workload includes an item creation request,
so use a disposable catalog instance.

`results.csv` reports request count, requests per second, client p50, p99 and
p99.9 in microseconds, unexpected HTTP statuses and transport errors. A 404
for a missing item and a 422 for an invalid identifier are expected. A trial
fails on unexpected statuses, transport errors, missing data or zero requests.
Percentiles come from wrk's latency histogram per route. The script keeps raw
worker logs and does not average percentiles. A short run is a smoke test.
For a performance comparison, alternate builds on an idle machine and repeat
the same workload several times.
