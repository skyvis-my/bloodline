# Benchmark results

2026-12-28, Apple M4 Pro, macOS 27.3.1, loopback, 64 keep-alive connections, single server process per fixture, 5 rounds, medians. Load average at end: 4.3.

## plaintext: `GET /`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 215,538 | 214,296–223,504 | 0.26 | 0.50 | 0.91 | 2.3 | 0 |
| Bloodline | Blood | 212,428 | 208,486–217,446 | 0.32 | 0.46 | 0.97 | 2.4 | 0 |
| Axum | Rust | 173,136 | 171,226–173,500 | 0.38 | 0.45 | 0.98 | 3.9 | 0 |
| Gin | Go | 152,098 | 146,815–153,344 | 0.41 | 0.88 | 0.99 | 16.7 | 0 |
| Fastify | Node | 119,955 | 115,292–122,614 | 0.51 | 1.00 | 1.04 | 100.1 | 0 |
| Hono | Node | 118,693 | 115,581–119,288 | 0.51 | 1.01 | 1.05 | 96.8 | 0 |
| Express | Node | 84,834 | 84,198–85,707 | 0.73 | 1.42 | 1.04 | 94.3 | 0 |
| FastAPI | Python | 34,231 | 32,099–35,298 | 1.79 | 3.57 | 0.99 | 48.5 | 0 |

## json: `GET /users/42`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 214,417 | 211,500–221,667 | 0.26 | 0.50 | 0.92 | 2.3 | 0 |
| Bloodline | Blood | 206,694 | 203,789–210,091 | 0.35 | 0.47 | 0.96 | 2.4 | 0 |
| Axum | Rust | 179,248 | 173,435–181,200 | 0.37 | 0.45 | 0.99 | 3.9 | 0 |
| Gin | Go | 141,714 | 137,490–144,580 | 0.44 | 0.95 | 0.99 | 17.0 | 0 |
| Fastify | Node | 114,679 | 112,453–116,774 | 0.54 | 1.05 | 1.01 | 100.9 | 0 |
| Hono | Node | 111,379 | 107,685–112,067 | 0.55 | 1.08 | 1.01 | 97.6 | 0 |
| Express | Node | 78,778 | 78,237–79,041 | 0.79 | 1.55 | 1.01 | 100.5 | 0 |
| FastAPI | Python | 24,308 | 24,006–24,507 | 2.57 | 5.13 | 1.00 | 48.6 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
| --- | ---: |
| Bloodline | 10 |
| Blust | 9 |
| Axum | 8 |
| Gin | 9 |
| Fastify | 68 |
| Hono | 47 |
| Express | 58 |
| FastAPI | 168 |
