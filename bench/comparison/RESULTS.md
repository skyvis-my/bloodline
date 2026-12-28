# Benchmark results

2026-12-28, Apple M4 Pro, macOS 27.3.1, loopback, 64 keep-alive connections, single server process per fixture, 5 rounds, medians. Load average at end: 10.8.

## plaintext: `GET /`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 198,440 | 189,676–263,303 | 0.33 | 0.59 | 0.91 | 2.3 | 0 |
| Bloodline | Blood | 188,566 | 180,915–212,555 | 0.35 | 0.63 | 0.97 | 2.4 | 0 |
| Axum | Rust | 165,852 | 138,301–169,778 | 0.40 | 0.48 | 0.98 | 3.9 | 0 |
| Gin | Go | 127,629 | 122,372–130,913 | 0.48 | 1.07 | 0.99 | 16.5 | 0 |
| Fastify | Node | 113,437 | 99,343–114,401 | 0.55 | 1.01 | 1.04 | 100.3 | 0 |
| Hono | Node | 110,957 | 101,321–115,046 | 0.58 | 0.97 | 1.05 | 97.3 | 0 |
| Express | Node | 78,218 | 67,900–83,601 | 0.80 | 1.34 | 1.04 | 94.4 | 0 |
| FastAPI | Python | 34,282 | 33,241–34,758 | 1.84 | 2.40 | 0.99 | 48.8 | 0 |

## json: `GET /users/42`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 201,395 | 189,188–207,052 | 0.32 | 0.61 | 0.92 | 2.3 | 0 |
| Bloodline | Blood | 192,496 | 180,735–206,232 | 0.36 | 0.62 | 0.97 | 2.4 | 0 |
| Axum | Rust | 166,758 | 160,301–169,051 | 0.39 | 0.47 | 0.99 | 4.0 | 0 |
| Gin | Go | 127,260 | 122,290–128,738 | 0.49 | 1.08 | 0.99 | 16.8 | 0 |
| Fastify | Node | 103,400 | 75,860–113,709 | 0.64 | 0.98 | 1.01 | 101.2 | 0 |
| Hono | Node | 101,646 | 97,807–113,352 | 0.65 | 0.97 | 1.01 | 98.0 | 0 |
| Express | Node | 74,049 | 69,727–77,122 | 0.86 | 1.40 | 1.01 | 100.6 | 0 |
| FastAPI | Python | 23,526 | 22,946–24,066 | 2.68 | 3.47 | 0.99 | 48.9 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
| --- | ---: |
| Bloodline | 9 |
| Blust | 9 |
| Axum | 9 |
| Gin | 9 |
| Fastify | 80 |
| Hono | 51 |
| Express | 63 |
| FastAPI | 292 |
