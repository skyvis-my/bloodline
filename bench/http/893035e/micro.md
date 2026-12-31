# Dispatch microbenchmarks

On 31 December 2026, [Bloodline 893035e](https://github.com/skyvis-my/bloodline/commit/893035e0ac0d4f38766667cb0a174d5f2fcd1655) handled the catalog lookup in 125.24 ns per call with zero heap allocations. These timings measure CPU work inside a release build on an Apple M4 Pro. All cases exclude request parsing and sockets. Only the two `wire` cases include response serialization. For throughput over loopback, see the [HTTP benchmarks](RESULTS.md).

Each case checks the response, warms up for 100,000 calls and times five batches of 100,000 calls. The tables show the median and range of the five batch averages, plus heap allocations and bytes per call. The three fixtures ran serially under Blood 0.0.28 and measured 14.5 million calls in total.

## Routing and dispatch

The first six cases pass a parsed request through the catalog router, handler and response policy. The last three use a guard that returns a vector of role IDs. A direct guard and a guard with a permission check each allocated one vector. Nested guards allocated two.

| Case | Median ns | Range in ns | Allocations | Bytes |
|---|---:|---:|---:|---:|
| `get` | 125.24 | 112.69–159.64 | 0 | 0 |
| `list` | 78.13 | 77.73–78.86 | 2 | 168 |
| `missing` | 79.71 | 79.38–79.93 | 0 | 0 |
| `invalid` | 72.21 | 71.64–72.70 | 0 | 0 |
| `ready` | 43.58 | 43.29–44.15 | 0 | 0 |
| `post` | 227.74 | 227.24–231.85 | 0 | 0 |
| `guard` | 53.30 | 53.10–53.96 | 1 | 64 |
| `check` | 53.49 | 52.38–54.52 | 1 | 64 |
| `nested` | 62.26 | 61.14–62.58 | 2 | 128 |

[Raw dispatch batches](catalog.tsv) · [Fixture](../../../examples/sample/benchmarks/catalog_micro.blood) · [Run the benchmark](../../PERF_CLI.md#isolating-routing-and-dispatch)

## Response policy after routing

The second fixture starts with a matched route. It checks response headers, including private cache handling, before timing. All four 32-header cases allocated zero bytes. The `many` case uses numbered fields, `mixed` uses common and similar-looking names, `first` starts with a cookie and `last` ends with a mixed-case Authorization field.

| Case | Median ns | Range in ns | Allocations | Bytes |
|---|---:|---:|---:|---:|
| `public` | 30.07 | 26.06–34.36 | 0 | 0 |
| `headers` | 39.57 | 35.61–45.17 | 0 | 0 |
| `credential` | 38.04 | 36.48–41.93 | 0 | 0 |
| `allowed` | 29.91 | 29.65–32.47 | 0 | 0 |
| `denied` | 42.07 | 41.45–42.24 | 0 | 0 |
| `hook` | 95.59 | 93.13–98.78 | 1 | 136 |
| `hook-denied` | 109.58 | 108.52–109.95 | 1 | 136 |
| `refresh` | 58.56 | 58.50–58.61 | 2 | 200 |
| `override` | 146.53 | 142.93–147.84 | 2 | 200 |
| `lowercase` | 34.54 | 32.98–36.27 | 0 | 0 |
| `cookie` | 33.86 | 31.83–34.83 | 0 | 0 |
| `proxy` | 33.67 | 32.86–34.00 | 0 | 0 |
| `many` | 30.55 | 30.46–31.07 | 0 | 0 |
| `mixed` | 58.17 | 57.70–58.50 | 0 | 0 |
| `first` | 15.83 | 15.83–15.87 | 0 | 0 |
| `last` | 74.64 | 74.60–74.74 | 0 | 0 |

[Raw policy batches](policy.tsv) · [Fixture](../../../examples/sample/benchmarks/policy_micro.blood) · [Run the benchmark](../../dx/README.md#bloodline-microbenchmarks)

## Public writers and serialization

The [comparison server](../../../examples/sample/benchmarks/comparison.blood) and this fixture share the same two routes. Each request contains one Host field. The fixture verifies both bodies and the default content type and frame protections before timing. The `dispatch` cases include route matching, the handler and response policy. The `wire` cases also write a complete HTTP response to a reusable buffer.

| Case | Median ns | Range in ns | Allocations | Bytes |
|---|---:|---:|---:|---:|
| `dispatch/` | 35.71 | 32.59–38.55 | 0 | 0 |
| `dispatch/users/42` | 56.42 | 52.59–62.77 | 0 | 0 |
| `wire/` | 53.55 | 53.40–54.45 | 0 | 0 |
| `wire/users/42` | 79.49 | 79.33–79.72 | 0 | 0 |

[Raw writer batches](comparison.tsv) · [Fixture](../../../examples/sample/benchmarks/comparison_micro.blood) · [Run the benchmark](../../comparison/README.md#isolate-dispatch-and-serialization)
