# Concurrency on a 256-route catalog

Bloodline served 211,338 requests/s at 64 connections and 215,920 at 256. The median rose by 2.2% while p99 latency climbed from 0.59 to 2.04 ms. The throughput ranges overlapped.

| Connections | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | bloodline | 54,085 | 53,733–54,093 | 18 | 20 | 23 | 3.34 | 36.3 |
| 1 | plain | 54,487 | 54,162–56,003 | 17 | 20 | 29 | 2.59 | 35.7 |
| 1 | elysia | 50,709 | 50,510–50,836 | 19 | 22 | 27 | 66.64 | 42.4 |
| 16 | bloodline | 196,270 | 181,499–198,516 | 73 | 103 | 200 | 3.36 | 99.2 |
| 16 | plain | 192,849 | 147,888–193,507 | 73 | 107 | 202 | 2.64 | 99.0 |
| 16 | elysia | 176,007 | 174,812–179,446 | 77 | 136 | 230 | 67.64 | 100.6 |
| 64 | bloodline | 211,338 | 206,703–216,969 | 285 | 441 | 586 | 3.39 | 99.3 |
| 64 | plain | 214,795 | 212,161–215,272 | 284 | 418 | 559 | 2.64 | 99.4 |
| 64 | elysia | 181,170 | 77,684–186,226 | 301 | 549 | 673 | 69.27 | 100.9 |
| 256 | bloodline | 215,920 | 206,033–217,332 | 1,140 | 1,310 | 2,040 | 3.53 | 99.8 |
| 256 | plain | 214,393 | 213,244–215,272 | 1,130 | 1,380 | 2,010 | 2.73 | 99.4 |
| 256 | elysia | 183,106 | 182,558–192,351 | 1,270 | 2,060 | 2,370 | 67.84 | 101.8 |

28,975,098 measured requests.

Each server handled the last static path in a 256-route catalog, `GET /catalog/255`. The response body was two bytes. Each row summarizes three five-second trials after warmup. The load generator and server shared an Apple M4 Pro on 31 December 2026. The initial one-minute load average was 7.13 on 14 logical CPUs. The CPU column measures the server process, where 100% is one core.

[Application results](RESULTS.md) · [Method](../README.md#reproduce) · [Raw measurements](scale/wrk.jsonl) · [Environment](scale/env.jsonl)
