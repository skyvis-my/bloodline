# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Bloodline | Blood | 178,285 | 135,756–205,538 | 0.37 | 0.82 | 0.94 | 2.4 | 0 |
| Blust | Blood | 167,776 | 128,687–214,437 | 0.35 | 1.02 | 0.84 | 2.2 | 0 |
| Axum | Rust | 156,204 | 102,912–160,476 | 0.41 | 0.91 | 0.96 | 3.8 | 0 |
| Gin | Go | 113,058 | 93,089–128,074 | 0.51 | 2.06 | 0.93 | 16.8 | 0 |
| Fastify | Node | 103,799 | 94,574–111,419 | 0.59 | 1.34 | 1.02 | 100.2 | 0 |
| Hono | Node | 97,589 | 85,456–105,088 | 0.62 | 2.00 | 1.00 | 97.4 | 0 |
| Express | Node | 72,695 | 61,634–78,848 | 0.79 | 2.58 | 0.99 | 96.2 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 171,269 | 122,495–201,121 | 0.34 | 1.02 | 0.85 | 2.2 | 0 |
| Bloodline | Blood | 166,899 | 151,035–190,463 | 0.37 | 1.03 | 0.93 | 2.5 | 0 |
| Axum | Rust | 146,403 | 125,491–160,199 | 0.43 | 1.30 | 0.92 | 4.1 | 0 |
| Gin | Go | 108,671 | 93,402–124,869 | 0.55 | 1.66 | 0.95 | 17.1 | 0 |
| Fastify | Node | 92,503 | 87,837–100,603 | 0.64 | 2.36 | 0.95 | 100.7 | 0 |
| Hono | Node | 82,771 | 66,458–103,351 | 0.67 | 3.38 | 0.89 | 97.8 | 0 |
| Express | Node | 71,833 | 63,708–74,221 | 0.84 | 2.21 | 0.98 | 100.5 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 8 |
| Blust | 7 |
| Axum | 9 |
| Gin | 12 |
| Fastify | 100 |
| Hono | 63 |
| Express | 85 |
