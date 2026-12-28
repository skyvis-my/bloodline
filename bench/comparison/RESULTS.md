# Benchmark results

2026-12-28, Apple M4 Pro, macOS 27.3.1, loopback, 64 keep-alive connections, single server process per fixture, 5 rounds, medians. Load average at end: 5.2.

## plaintext: `GET /`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 201,566 | 192,884–213,281 | 0.30 | 0.64 | 0.91 | 2.3 | 0 |
| Bloodline | Blood | 187,855 | 183,210–195,525 | 0.37 | 0.58 | 0.96 | 2.3 | 0 |
| Axum | Rust | 157,219 | 155,888–166,789 | 0.42 | 0.52 | 0.98 | 4.0 | 0 |
| Gin | Go | 121,695 | 116,664–130,137 | 0.51 | 1.07 | 0.98 | 16.7 | 0 |
| Fastify | Node | 105,196 | 99,029–109,062 | 0.60 | 1.01 | 1.04 | 100.2 | 0 |
| Hono | Node | 101,399 | 96,830–107,434 | 0.61 | 1.03 | 1.04 | 97.4 | 0 |
| Express | Node | 81,064 | 78,217–81,475 | 0.76 | 1.44 | 1.04 | 94.7 | 0 |
| FastAPI | Python | 33,232 | 32,910–33,788 | 1.84 | 3.37 | 0.99 | 49.0 | 0 |

## json: `GET /users/42`

| Server | Language | Requests/s (median) | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Blust | Blood | 190,893 | 184,555–204,457 | 0.33 | 0.66 | 0.92 | 2.3 | 0 |
| Bloodline | Blood | 189,284 | 184,653–189,617 | 0.37 | 0.55 | 0.97 | 2.4 | 0 |
| Axum | Rust | 154,366 | 147,961–158,740 | 0.43 | 0.50 | 0.98 | 4.0 | 0 |
| Gin | Go | 118,307 | 114,708–127,573 | 0.53 | 1.11 | 0.99 | 17.0 | 0 |
| Fastify | Node | 101,013 | 99,278–109,875 | 0.62 | 0.97 | 1.01 | 100.8 | 0 |
| Hono | Node | 99,023 | 95,878–104,657 | 0.64 | 1.04 | 1.01 | 97.9 | 0 |
| Express | Node | 74,499 | 73,154–75,372 | 0.83 | 1.54 | 1.00 | 100.8 | 0 |
| FastAPI | Python | 22,994 | 22,785–23,242 | 2.70 | 5.29 | 0.99 | 49.1 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
| --- | ---: |
| Bloodline | 9 |
| Blust | 8 |
| Axum | 8 |
| Gin | 9 |
| Fastify | 76 |
| Hono | 50 |
| Express | 62 |
| FastAPI | 185 |
