# Concurrency on a 256-route catalog

Bloodline served 211,820 requests/s at 64 connections and 215,737 at 256. The extra connections raised median throughput by 1.8%, while p99 climbed from 0.57 to 2.06 ms. The throughput ranges overlapped.

| Connections | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | bloodline | 51,727 | 51,585–57,843 | 19 | 20 | 23 | 3.36 | 36.0 |
| 1 | plain | 52,003 | 51,548–52,094 | 19 | 20 | 23 | 2.59 | 35.7 |
| 1 | elysia | 48,988 | 48,888–49,219 | 19 | 23 | 27 | 65.94 | 42.0 |
| 16 | bloodline | 204,171 | 200,332–211,081 | 72 | 90 | 186 | 3.39 | 99.4 |
| 16 | plain | 189,470 | 169,207–209,052 | 72 | 111 | 204 | 2.61 | 99.1 |
| 16 | elysia | 174,625 | 174,226–181,008 | 78 | 135 | 227 | 67.78 | 100.2 |
| 64 | bloodline | 211,820 | 184,899–215,602 | 289 | 423 | 567 | 3.42 | 99.5 |
| 64 | plain | 218,667 | 218,112–220,159 | 282 | 401 | 511 | 2.64 | 99.6 |
| 64 | elysia | 189,740 | 175,626–196,547 | 291 | 542 | 634 | 67.41 | 101.0 |
| 256 | bloodline | 215,737 | 206,628–217,653 | 1,140 | 1,200 | 2,060 | 3.53 | 99.6 |
| 256 | plain | 216,838 | 207,715–220,413 | 1,140 | 1,200 | 2,040 | 2.73 | 99.4 |
| 256 | elysia | 181,973 | 177,162–184,809 | 1,270 | 2,150 | 2,420 | 67.47 | 101.4 |

29,770,186 measured requests.

Each server handled the last static path in a 256-route catalog, `GET /catalog/255`. The response body was two bytes. Each row summarizes three five-second trials after warmup. The load generator and server shared an Apple M4 Pro on 31 December 2026. The initial one-minute load average was 7.62 on 14 logical CPUs. The CPU column measures the server process, where 100% is one core.

[Application results](RESULTS.md) · [Method](../README.md#reproduce) · [Raw measurements](scale/wrk.jsonl) · [Environment](scale/env.jsonl)
