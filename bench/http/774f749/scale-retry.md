# Concurrency on a 256-route catalog

| Connections | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | bloodline | 56,607 | 55,673–63,733 | 16 | 21 | 386 | 3.27 | 34.6 |
| 1 | plain | 55,811 | 55,615–55,894 | 16 | 25 | 2,000 | 2.69 | 34.0 |
| 1 | elysia | 54,210 | 51,049–56,790 | 17 | 23 | 96 | 65.81 | 41.5 |
| 16 | bloodline | 175,024 | 149,746–186,480 | 81 | 149 | 176 | 3.30 | 97.5 |
| 16 | plain | 168,330 | 166,158–180,462 | 83 | 154 | 697 | 2.70 | 96.3 |
| 16 | elysia | 145,947 | 128,314–165,439 | 89 | 209 | 2,180 | 67.11 | 92.4 |
| 64 | bloodline | 177,804 | 168,325–189,160 | 362 | 410 | 1,030 | 3.31 | 95.3 |
| 64 | plain | 179,011 | 171,960–182,119 | 363 | 406 | 1,020 | 2.75 | 97.5 |
| 64 | elysia | 163,484 | 149,293–167,259 | 394 | 502 | 1,780 | 67.19 | 99.7 |
| 256 | bloodline | 161,985 | 155,477–179,113 | 1,470 | 2,580 | 8,380 | 3.41 | 94.3 |
| 256 | plain | 175,813 | 166,180–191,594 | 1,460 | 1,590 | 4,170 | 2.81 | 98.2 |
| 256 | elysia | 169,294 | 160,305–185,532 | 1,520 | 1,780 | 3,470 | 67.78 | 101.0 |

25,806,311 measured requests.

The last static path in a 256-route catalog was measured at four connection counts. Each row summarizes three five-second trials after warmup. The initial matrix stopped on one plain Blood timeout at 64 connections. The table reports a full repeat with unchanged error checks. At 256 connections Bloodline had the highest p99 of the three servers.

[Raw measurements](scale-retry/wrk.jsonl) · [Application results](RESULTS.md)
