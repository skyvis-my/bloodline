# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 190,955 | 156,962–196,454 | 0.32 | 0.63 | 0.93 | 2.2 | 0 |
| Bloodline | Blood | 177,537 | 159,949–182,494 | 0.32 | 0.77 | 0.98 | 2.4 | 0 |
| Axum | Rust | 174,459 | 162,362–179,590 | 0.34 | 0.63 | 0.98 | 3.8 | 0 |
| Gin | Go | 133,449 | 126,672–134,514 | 0.47 | 0.94 | 0.99 | 16.8 | 0 |
| Fastify | Node | 108,988 | 105,718–110,910 | 0.56 | 1.12 | 1.04 | 100.0 | 0 |
| Hono | Node | 108,300 | 104,145–110,721 | 0.56 | 1.13 | 1.05 | 96.7 | 0 |
| Express | Node | 82,139 | 80,112–84,852 | 0.77 | 1.45 | 1.04 | 94.5 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 187,292 | 166,124–191,646 | 0.27 | 0.67 | 0.94 | 2.2 | 0 |
| Bloodline | Blood | 184,664 | 160,047–187,764 | 0.32 | 0.71 | 0.98 | 2.4 | 0 |
| Axum | Rust | 161,556 | 140,786–170,878 | 0.35 | 0.64 | 0.98 | 3.9 | 0 |
| Gin | Go | 126,268 | 116,425–127,259 | 0.50 | 0.97 | 0.99 | 17.1 | 0 |
| Fastify | Node | 105,925 | 102,770–110,368 | 0.57 | 1.15 | 1.01 | 100.8 | 0 |
| Hono | Node | 102,429 | 98,906–105,248 | 0.61 | 1.20 | 1.01 | 97.2 | 0 |
| Express | Node | 74,651 | 73,477–77,777 | 0.84 | 1.63 | 1.01 | 100.2 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 5 |
| Blust | 5 |
| Axum | 5 |
| Gin | 6 |
| Fastify | 74 |
| Hono | 47 |
| Express | 60 |
