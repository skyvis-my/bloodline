# HTTP benchmark results

On 29 December 2026, Bloodline `774f749` recorded higher median throughput than Elysia on three of four routes. Elysia served 123,558 guarded orders per second versus 113,282 for Bloodline. Plain Blood led that route at 142,624. On the user lookup, Bloodline’s p99 reached 86.85 ms versus 31.33 ms for Elysia.

The application, route-count and instrumentation tables cover 81 measured trials on an Apple M4 Pro. The one-minute load average started at 17.77 on 14 logical CPUs. The ranges overlap substantially. Treat the medians as observations on a shared machine. The earlier Bloodline build (`before`) is `352f4ab`. Both builds use the same historical handlers and omit the unrelated storage demo.

[Method and reproduction](../README.md) · [Catalog concurrency](scale-retry.md) · [Response allocations](payload.md) · [Separate eight-framework comparison](../../comparison/README.md)

## Application

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 150,550 | 37,245–158,200 | 360 | 890 | 7110 | 2.55 | 11.08 |
| Hello | before | 119,081 | 55,140–168,278 | 380 | 3010 | 20240 | 2.53 | 16.88 |
| Hello | plain | 84,544 | 48,785–141,447 | 459 | 7290 | 37150 | 2.22 | 11.23 |
| Hello | elysia | 70,449 | 52,238–114,930 | 681 | 10760 | 32220 | 47.91 | 76.93 |
| ID | bloodline | 108,519 | 31,995–126,144 | 394 | 5120 | 86850 | 1.97 | 11.08 |
| ID | before | 66,950 | 45,925–102,758 | 732 | 18630 | 86490 | 2.50 | 16.88 |
| ID | plain | 101,029 | 38,567–156,706 | 394 | 7900 | 47700 | 2.23 | 11.23 |
| ID | elysia | 61,403 | 47,825–142,335 | 747 | 11210 | 31330 | 70.73 | 76.93 |
| Create | bloodline | 130,876 | 66,368–147,141 | 381 | 960 | 6900 | 2.61 | 11.08 |
| Create | before | 103,749 | 50,637–111,598 | 411 | 5210 | 55350 | 1.88 | 16.88 |
| Create | plain | 88,793 | 80,279–121,645 | 444 | 3600 | 37210 | 1.67 | 11.23 |
| Create | elysia | 71,443 | 49,678–86,984 | 536 | 5610 | 40410 | 57.86 | 76.93 |
| Order | bloodline | 113,282 | 80,060–161,998 | 395 | 2450 | 14880 | 1.92 | 11.08 |
| Order | before | 110,525 | 49,860–162,790 | 401 | 2830 | 52080 | 2.52 | 16.88 |
| Order | plain | 142,624 | 128,991–160,013 | 370 | 708 | 6260 | 1.66 | 11.23 |
| Order | elysia | 123,558 | 67,737–124,842 | 458 | 817 | 4100 | 66.81 | 76.93 |

14,521,871 measured requests, zero reported socket or HTTP errors.

- Hello, bloodline 1.264× vs before, 1.781× vs plain, 2.137× vs elysia
- ID, bloodline 1.621× vs before, 1.074× vs plain, 1.767× vs elysia
- Create, bloodline 1.261× vs before, 1.474× vs plain, 1.832× vs elysia
- Order, bloodline 1.025× vs before, 0.794× vs plain, 0.917× vs elysia

## Static routes

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| /hot | before-10 | 172,106 | 158,641–174,205 | 369 | 401 | 699 | 2.47 | 7.77 |
| /hot | after-10 | 169,884 | 157,448–176,919 | 370 | 424 | 1690 | 2.50 | 10.08 |
| /hot | before-100 | 169,550 | 143,663–170,618 | 371 | 425 | 2350 | 2.80 | 7.51 |
| /hot | after-100 | 154,208 | 112,853–162,947 | 373 | 627 | 18780 | 2.84 | 9.18 |
| /hot | before-1000 | 170,253 | 140,915–179,024 | 370 | 409 | 1200 | 4.08 | 6.73 |
| /hot | after-1000 | 120,083 | 117,515–168,658 | 382 | 2600 | 43110 | 4.25 | 7.23 |
| /hot | before-10000 | 167,101 | 164,259–173,222 | 369 | 459 | 1320 | 21.48 | 9.85 |
| /hot | after-10000 | 168,572 | 147,039–171,909 | 369 | 412 | 1480 | 26.94 | 7.42 |

11,732,791 measured requests, zero reported socket or HTTP errors.

- after-10 / before-10 0.987×
- after-100 / before-100 0.910×
- after-1000 / before-1000 0.705×
- after-10000 / before-10000 1.009×

## Instrumentation

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bare | 175,818 | 146,850–181,786 | 370 | 405 | 732 | 2.61 | 9.15 |
| Hello | metrics | 143,121 | 141,221–162,757 | 377 | 827 | 4820 | 2.64 | 6.58 |
| Hello | tracing | 140,022 | 138,063–140,089 | 475 | 525 | 940 | 2.62 | 6.44 |

4,246,864 measured requests, zero reported socket or HTTP errors.

- Hello, bare 1.228× vs metrics, 1.256× vs tracing


Raw measurements for [application routes](core/wrk.jsonl), [static routes](counts/wrk.jsonl) and [instrumentation](telemetry/wrk.jsonl).
