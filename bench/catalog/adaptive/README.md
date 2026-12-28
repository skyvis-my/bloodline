# Adaptive admission throughput

Measured on December 28, 2026 on a shared 14-core Apple M4 Pro with 24 GB of memory. The test used Blood 0.0.25, wrk 4.2.0 and macOS loopback HTTP/1.1.

## Results

No consistent throughput penalty was visible across 6,230,292 measured requests. All 48 timed trials completed without reported socket errors or non-success responses. The fresh-connection results were especially noisy. This experiment does not establish equivalence or a portable performance bound.

| Workload | Off median req/s | On median req/s | Median paired change | Middle 50% of changes | Pairs faster with adaptation |
|---|---:|---:|---:|---:|---:|
| Keep-alive | 45,968 | 46,569 | −0.03% | −2.34% to +1.34% | 6 of 12 |
| New connection per request | 8,498 | 8,582 | +0.11% | −1.55% to +4.14% | 8 of 12 |

The median paired change in worker CPU time per request was −0.03% for keep-alive and −0.01% for fresh connections. Both are small relative to run-to-run variation. See the [trial data](results.csv) and [environment](environment.txt).

## What changed between runs

The [runner](run.sh) extracts commit `4fc0c3e15706a0364c0dbfe016440e351e4821fa` and adds one command-line switch to the catalog in a temporary directory. Both workers use the same release binary and the same 32 MiB sizing budget and 512-connection ceiling. The budget is a configuration input on macOS. No container memory limit or artificial pressure was applied.

Off means `ConnectionBudget.adaptive = false`. Startup sizing and the framework's socket wrapper remain installed. On enables active connection tracking and memory checks roughly every 250 ms. The benchmark measures the cost of leaving the feature enabled during normal service. It does not measure intentional shedding or the Linux choice between poll and io_uring.

## Protocol

Each pair launches fresh workers on different ports and checks the JSON response from `GET /items/42` before and after measurement. Both receive one second of warmup with persistent connections. The two wrk clients wait at a barrier before timing. Launch order alternates across 12 pairs per workload. The clients and servers share one host, so absolute rates reflect competition for CPU and loopback resources.

- Keep-alive uses two wrk threads and 32 connections per worker for five seconds.
- Fresh connections use two threads and eight connections per worker for one second with `Connection: close`. The runner waits between bursts when macOS has over 4,000 sockets in TIME_WAIT in its default ephemeral port range.

Exploratory trials ran into connection failures. A sequential 32-client fresh-connection trial reported 27 failed connects. A five-second simultaneous trial with eight clients reported eight failed connects per worker. At that point approximately 16,700 local ephemeral sockets were in TIME_WAIT. The final protocol shortened fresh-connection bursts and waited for ports to recycle. The exploratory runs are excluded from the summary.

The effect estimate is the median of the 12 within-pair percentage changes, calculated as `100 × (on / off − 1)`. Absolute throughput medians are reported separately and may come from different pairs. The middle 50% uses the medians of the lower and upper six changes. CPU time per request is approximate, derived from the worker's cumulative CPU time in `ps` immediately around wrk. RSS is a post-trial snapshot. Raw p99 values include wrk's original units.

## Reproduce

Run from the repository root with Git, Blood, wrk, curl, awk, ps and shasum installed. Choose a fresh output directory and leave ports 22405 through 22452 free.

```sh
sh bench/catalog/adaptive/run.sh bin/catalog-paired
awk -f bench/catalog/adaptive/summary.awk bin/catalog-paired/results.csv
```

The runner rejects a trial if wrk reports socket errors or non-success HTTP statuses. It leaves the logs in the output directory for review.
