# Dispatch microbenchmarks

On 31 December 2026, [Bloodline eeeb515](https://github.com/skyvis-my/bloodline/commit/eeeb5157d72b618a962c216fec8890e9196c29b1) handled the catalog lookup in 113.37 ns per call with zero heap allocations. These timings measure CPU work inside a release build on an Apple M4 Pro. They exclude HTTP parsing, wire serialization and sockets. For throughput over loopback, see the [HTTP benchmarks](RESULTS.md).

Each case checks the response, warms up for 100,000 calls and times five batches of 100,000 calls. The tables show the median and range of the five batch averages, plus heap allocations and bytes per call. The two fixtures ran serially under Blood 0.0.28 and measured 12.5 million calls in total.

## Routing and dispatch

The first six cases pass a parsed request through the catalog router, handler and response policy. The last three use a guard that returns a vector of role IDs. A direct guard and a guard with a permission check each allocated one vector. Nested guards allocated two.

| Case | Median ns | Range in ns | Allocations | Bytes |
|---|---:|---:|---:|---:|
| `get` | 113.37 | 112.91–113.78 | 0 | 0 |
| `list` | 80.39 | 80.04–81.25 | 2 | 168 |
| `missing` | 81.61 | 80.69–82.20 | 0 | 0 |
| `invalid` | 72.49 | 72.31–72.85 | 0 | 0 |
| `ready` | 45.02 | 45.00–45.13 | 0 | 0 |
| `post` | 229.20 | 224.69–231.82 | 0 | 0 |
| `guard` | 52.86 | 52.73–53.57 | 1 | 64 |
| `check` | 53.31 | 53.07–53.70 | 1 | 64 |
| `nested` | 63.23 | 62.11–63.93 | 2 | 128 |

[Raw dispatch batches](catalog.tsv) · [Fixture](../../../examples/sample/benchmarks/catalog_micro.blood) · [Run the benchmark](../../PERF_CLI.md#isolating-routing-and-dispatch)

## Response policy after routing

The second fixture starts with a matched route. It checks response headers, including private cache handling, before timing. All four 32-header cases allocated zero bytes. The `many` case uses numbered fields, `mixed` uses common and similar-looking names, `first` starts with a cookie and `last` ends with a mixed-case Authorization field.

| Case | Median ns | Range in ns | Allocations | Bytes |
|---|---:|---:|---:|---:|
| `public` | 15.83 | 15.65–15.87 | 0 | 0 |
| `headers` | 32.61 | 28.05–34.00 | 0 | 0 |
| `credential` | 37.05 | 35.00–38.60 | 0 | 0 |
| `allowed` | 33.82 | 32.40–34.01 | 0 | 0 |
| `denied` | 46.07 | 44.87–46.78 | 0 | 0 |
| `hook` | 107.07 | 101.91–112.03 | 1 | 136 |
| `hook-denied` | 119.90 | 112.29–124.27 | 1 | 136 |
| `refresh` | 69.38 | 68.11–74.37 | 2 | 200 |
| `override` | 162.96 | 151.88–168.05 | 2 | 200 |
| `lowercase` | 36.36 | 34.49–36.73 | 0 | 0 |
| `cookie` | 34.82 | 34.40–35.38 | 0 | 0 |
| `proxy` | 35.06 | 34.60–35.89 | 0 | 0 |
| `many` | 32.85 | 32.42–33.11 | 0 | 0 |
| `mixed` | 60.84 | 60.42–61.36 | 0 | 0 |
| `first` | 18.72 | 18.64–19.22 | 0 | 0 |
| `last` | 77.74 | 77.37–78.07 | 0 | 0 |

[Raw policy batches](policy.tsv) · [Fixture](../../../examples/sample/benchmarks/policy_micro.blood) · [Run the benchmark](../../dx/README.md#bloodline-microbenchmarks)
