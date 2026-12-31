# HTTP benchmark results

On 31 December 2026, [Bloodline eeeb515](https://github.com/skyvis-my/bloodline/commit/eeeb5157d72b618a962c216fec8890e9196c29b1) served 203,086–214,302 requests/s across four application routes. The guarded order showed the largest difference from [the baseline](https://github.com/skyvis-my/bloodline/commit/5e1d55ecb416e9abcd139e6a662230817b50c345), up 5.4% at the median. Plain Blood led on user lookup, creation and guarded orders. Bloodline led on the greeting.

The tables cover 81 measured trials and 48,838,076 requests on a shared Apple M4 Pro. Each cell summarizes three trials. All four servers passed the same 14 application checks. Both Bloodline builds used Blood 0.0.28 and the same user schema. The baseline appears as `before` and the current build as `bloodline` or `after`. The one-minute load averages at the start of the three tests were 6.12, 7.14 and 6.61 on 14 logical CPUs.

[Method and reproduction](../README.md) · [Catalog concurrency](scale.md) · [Response allocations](payload.md) · [Dispatch microbenchmarks](micro.md) · [Seven-framework comparison](../../comparison/README.md)

## Application

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 214,110 | 211,288–216,819 | 287 | 402 | 543 | 2.55 | 5.34 |
| Hello | before | 208,673 | 206,810–219,216 | 291 | 419 | 561 | 2.52 | 5.39 |
| Hello | plain | 207,767 | 172,781–219,070 | 281 | 398 | 601 | 2.16 | 5.33 |
| Hello | elysia | 173,536 | 86,041–188,962 | 296 | 567 | 682 | 64.78 | 32.69 |
| ID | bloodline | 214,302 | 206,208–215,674 | 248 | 474 | 533 | 2.55 | 5.34 |
| ID | before | 209,823 | 202,756–215,265 | 251 | 491 | 583 | 2.55 | 5.39 |
| ID | plain | 217,269 | 207,643–217,468 | 287 | 418 | 526 | 2.19 | 5.33 |
| ID | elysia | 168,856 | 147,156–180,705 | 312 | 573 | 697 | 69.66 | 32.69 |
| Create | bloodline | 203,086 | 201,135–208,140 | 265 | 514 | 607 | 2.62 | 5.34 |
| Create | before | 200,433 | 194,826–212,832 | 270 | 521 | 614 | 2.59 | 5.39 |
| Create | plain | 216,932 | 209,095–217,091 | 286 | 440 | 538 | 2.19 | 5.33 |
| Create | elysia | 150,851 | 148,982–152,242 | 377 | 599 | 910 | 75.09 | 32.69 |
| Order | bloodline | 210,986 | 202,844–216,906 | 256 | 502 | 583 | 2.56 | 5.34 |
| Order | before | 200,253 | 163,866–201,789 | 267 | 515 | 614 | 2.55 | 5.39 |
| Order | plain | 212,038 | 162,847–214,450 | 250 | 492 | 570 | 2.19 | 5.33 |
| Order | elysia | 129,821 | 117,755–171,039 | 532 | 611 | 1010 | 70.67 | 32.69 |

28,663,330 measured requests, zero reported socket or HTTP errors.

- Hello, bloodline 1.026× vs before, 1.031× vs plain, 1.234× vs elysia
- ID, bloodline 1.021× vs before, 0.986× vs plain, 1.269× vs elysia
- Create, bloodline 1.013× vs before, 0.936× vs plain, 1.346× vs elysia
- Order, bloodline 1.054× vs before, 0.995× vs plain, 1.625× vs elysia

## Static routes

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| /hot | before-10 | 217,814 | 201,031–220,920 | 285 | 384 | 513 | 2.44 | 5.19 |
| /hot | after-10 | 213,603 | 210,055–214,478 | 288 | 415 | 554 | 2.50 | 5.32 |
| /hot | before-100 | 214,720 | 204,410–219,590 | 284 | 412 | 557 | 2.84 | 5.09 |
| /hot | after-100 | 208,370 | 170,771–213,688 | 287 | 480 | 589 | 2.86 | 5.16 |
| /hot | before-1000 | 214,508 | 207,124–218,316 | 249 | 463 | 553 | 4.45 | 5.15 |
| /hot | after-1000 | 211,088 | 210,007–214,188 | 245 | 465 | 565 | 4.55 | 5.15 |
| /hot | before-10000 | 211,405 | 211,113–217,408 | 286 | 416 | 573 | 28.97 | 5.52 |
| /hot | after-10000 | 211,434 | 210,837–217,864 | 241 | 463 | 556 | 30.30 | 5.53 |

15,701,506 measured requests, zero reported socket or HTTP errors.

- after-10 / before-10 0.981×
- after-100 / before-100 0.970×
- after-1000 / before-1000 0.984×
- after-10000 / before-10000 1.000×

## Instrumentation

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bare | 164,886 | 48,298–214,358 | 369 | 538 | 714 | 2.61 | 6.18 |
| Hello | metrics | 197,508 | 169,982–219,426 | 276 | 499 | 627 | 2.62 | 5.63 |
| Hello | tracing | 153,313 | 121,909–154,191 | 395 | 433 | 812 | 2.64 | 5.06 |

4,473,240 measured requests, zero reported socket or HTTP errors.

- Hello, bare 0.835× vs metrics, 1.075× vs tracing

## Interpreting the results

At 10,000 static routes, both versions served about 211,400 requests/s. The current build used 30.30 MiB versus 28.97 MiB for the baseline. At 10, 100 and 1,000 routes, the current build had a lower median. All four ranges overlapped their respective baselines. The test repeatedly hits one known path.

The bare handler ranged from 48,298 to 214,358 requests/s. Its median fell below the metrics-enabled handler in this run. The spread is too wide to conclude that enabling metrics improves throughput. Logging and sampled tracing sent output to the null device.

The separate seven-framework comparison uses a different client, request count and server fixture. Compare rates within each table.

[Application trials](core/wrk.jsonl) · [Static route trials](counts/wrk.jsonl) · [Instrumentation trials](telemetry/wrk.jsonl) · [Environment](core/env.jsonl)
