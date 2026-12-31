# HTTP benchmark results

On 31 December 2026, [Bloodline 893035e](https://github.com/skyvis-my/bloodline/commit/893035e0ac0d4f38766667cb0a174d5f2fcd1655) served **206,964–215,219 requests/s** across four application routes on a shared Apple M4 Pro. Compared with [the baseline](https://github.com/skyvis-my/bloodline/commit/5e1d55ecb416e9abcd139e6a662230817b50c345), the medians for the greeting, lookup and guarded order rose by less than 1%. Validated creation fell by 1.8%. Plain Blood had the highest median on all four routes.

The tables cover 81 measured trials and 49,328,782 requests. Each cell summarizes three trials. All four servers passed the same 14 application checks. Both Bloodline builds used Blood 0.0.28 and the same user schema. The baseline appears as `before` and the current build as `bloodline` or `after`. The one-minute load averages at the start of the three tests were 5.47, 6.48 and 8.05 on 14 logical CPUs.

[Method and reproduction](../README.md) · [Catalog concurrency](scale.md) · [Response allocations](payload.md) · [Dispatch microbenchmarks](micro.md) · [Seven-framework comparison](../../comparison/README.md)

## Application

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 215,219 | 207,763–216,794 | 285 | 393 | 521 | 2.55 | 5.24 |
| Hello | before | 213,302 | 211,606–214,140 | 279 | 443 | 542 | 2.52 | 5.62 |
| Hello | plain | 216,854 | 214,759–217,346 | 278 | 329 | 513 | 2.17 | 5.25 |
| Hello | elysia | 192,830 | 187,284–198,095 | 286 | 531 | 615 | 65.27 | 32.60 |
| ID | bloodline | 212,368 | 68,650–214,716 | 252 | 461 | 593 | 2.55 | 5.24 |
| ID | before | 210,648 | 176,302–217,638 | 251 | 483 | 574 | 2.55 | 5.62 |
| ID | plain | 212,814 | 161,939–217,582 | 284 | 425 | 565 | 2.19 | 5.25 |
| ID | elysia | 181,801 | 141,115–187,191 | 303 | 552 | 672 | 69.61 | 32.60 |
| Create | bloodline | 206,964 | 194,577–211,337 | 264 | 510 | 588 | 2.62 | 5.24 |
| Create | before | 210,778 | 202,716–211,930 | 266 | 504 | 575 | 2.58 | 5.62 |
| Create | plain | 211,507 | 206,482–216,515 | 266 | 453 | 581 | 2.17 | 5.25 |
| Create | elysia | 151,141 | 131,004–152,620 | 375 | 597 | 910 | 74.83 | 32.60 |
| Order | bloodline | 211,165 | 210,160–214,681 | 255 | 493 | 577 | 2.56 | 5.24 |
| Order | before | 209,288 | 207,159–214,699 | 258 | 500 | 585 | 2.55 | 5.62 |
| Order | plain | 215,631 | 209,017–216,921 | 247 | 475 | 564 | 2.19 | 5.25 |
| Order | elysia | 163,882 | 163,006–172,523 | 334 | 574 | 736 | 71.50 | 32.60 |

29,210,893 measured requests, zero reported socket or HTTP errors.

- Hello, bloodline 1.009× vs before, 0.992× vs plain, 1.116× vs elysia
- ID, bloodline 1.008× vs before, 0.998× vs plain, 1.168× vs elysia
- Create, bloodline 0.982× vs before, 0.979× vs plain, 1.369× vs elysia
- Order, bloodline 1.009× vs before, 0.979× vs plain, 1.289× vs elysia

## Static routes

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| /hot | before-10 | 202,731 | 105,385–204,145 | 290 | 486 | 621 | 2.47 | 5.62 |
| /hot | after-10 | 210,757 | 210,133–212,602 | 253 | 463 | 578 | 2.48 | 5.20 |
| /hot | before-100 | 209,824 | 149,078–215,181 | 288 | 428 | 575 | 2.84 | 5.34 |
| /hot | after-100 | 215,992 | 199,938–216,984 | 284 | 388 | 522 | 2.83 | 5.04 |
| /hot | before-1000 | 210,151 | 208,508–215,437 | 286 | 448 | 572 | 4.42 | 5.06 |
| /hot | after-1000 | 213,757 | 166,282–215,303 | 247 | 473 | 577 | 4.53 | 5.10 |
| /hot | before-10000 | 212,074 | 183,115–214,972 | 284 | 469 | 587 | 29.02 | 5.60 |
| /hot | after-10000 | 210,339 | 162,037–215,787 | 246 | 478 | 561 | 30.31 | 8.97 |

14,811,653 measured requests, zero reported socket or HTTP errors.

- after-10 / before-10 1.040×
- after-100 / before-100 1.029×
- after-1000 / before-1000 1.017×
- after-10000 / before-10000 0.992×

## Instrumentation

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bare | 213,685 | 211,856–214,792 | 283 | 438 | 523 | 2.59 | 5.52 |
| Hello | metrics | 209,850 | 202,337–213,361 | 250 | 473 | 558 | 2.62 | 5.30 |
| Hello | tracing | 147,633 | 147,160–150,990 | 399 | 536 | 860 | 2.59 | 5.02 |

5,306,236 measured requests, zero reported socket or HTTP errors.

- Hello, bare 1.018× vs metrics, 1.447× vs tracing

## Interpreting the results

One of the three Bloodline lookup trials fell to 68,650 requests/s. The other two exceeded 212,000. The spread on this shared host makes small differences in the medians hard to interpret. All trials are included.

At 10,000 static routes, the current build served 210,339 requests/s and used 30.31 MiB. The baseline served 212,074 requests/s and used 29.02 MiB. These trials repeatedly hit one known path.

The bare and metrics-enabled handlers had overlapping ranges. Access logging with 1% sampled tracing reduced median throughput by 31% against the bare handler, even with output sent to the null device.

The seven-framework comparison uses a different client, request count and server fixture. Compare rates within each workload.

[Application trials](core/wrk.jsonl) · [Static route trials](counts/wrk.jsonl) · [Instrumentation trials](telemetry/wrk.jsonl) · [Environment](core/env.jsonl)
