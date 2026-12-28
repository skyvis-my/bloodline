# Benchmark results

2026-12-28, Apple M4 Pro, macOS 27.3.1, loopback, 64 keep-alive connections, single server process per fixture, 5 rounds, medians. Load average at end: 17.9.

## plaintext: `GET /`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 181,588 | 114,091–201,969 | 0.34 | 0.97 | 0.85 | 2.3 | 0 |
| Bloodline | Blood | 167,586 | 153,861–180,515 | 0.37 | 1.47 | 0.83 | 2.4 | 0 |
| Axum | Rust | 128,912 | 64,683–171,583 | 0.43 | 2.29 | 0.81 | 3.9 | 0 |
| Gin | Go | 106,103 | 86,231–143,605 | 0.55 | 1.90 | 0.93 | 16.6 | 0 |
| Hono | Node | 96,644 | 79,023–100,783 | 0.62 | 2.02 | 0.99 | 96.9 | 0 |
| Fastify | Node | 92,927 | 82,165–99,160 | 0.63 | 1.98 | 0.96 | 100.3 | 0 |
| Express | Node | 73,467 | 65,488–74,345 | 0.81 | 2.18 | 1.00 | 95.0 | 0 |
| FastAPI | Python | 32,015 | 26,279–33,272 | 1.89 | 3.91 | 0.97 | 48.9 | 0 |

## json: `GET /users/42`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Bloodline | Blood | 171,483 | 111,471–183,149 | 0.37 | 1.14 | 0.90 | 2.4 | 0 |
| Blust | Blood | 138,204 | 131,995–205,323 | 0.35 | 2.56 | 0.72 | 2.3 | 0 |
| Axum | Rust | 116,877 | 95,171–178,610 | 0.45 | 2.15 | 0.80 | 4.0 | 0 |
| Gin | Go | 111,877 | 70,679–116,250 | 0.55 | 1.59 | 0.94 | 16.9 | 0 |
| Fastify | Node | 93,627 | 85,942–96,611 | 0.65 | 1.67 | 0.98 | 100.9 | 0 |
| Hono | Node | 89,056 | 87,105–97,621 | 0.67 | 1.87 | 0.97 | 97.4 | 0 |
| Express | Node | 68,413 | 58,400–71,695 | 0.87 | 2.06 | 0.98 | 100.8 | 0 |
| FastAPI | Python | 22,608 | 17,764–23,298 | 2.73 | 5.16 | 0.99 | 48.9 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
| --- | ---: |
| Bloodline | 9 |
| Blust | 8 |
| Axum | 9 |
| Gin | 27 |
| Fastify | 117 |
| Hono | 56 |
| Express | 87 |
| FastAPI | 223 |
