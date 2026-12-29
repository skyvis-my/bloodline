# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 197,246 | 150,045–229,489 | 0.32 | 0.72 | 0.87 | 2.2 | 0 |
| Bloodline | Blood | 179,782 | 151,606–222,785 | 0.37 | 1.01 | 0.91 | 2.5 | 0 |
| Axum | Rust | 160,815 | 128,585–167,402 | 0.41 | 0.79 | 0.97 | 3.9 | 0 |
| Gin | Go | 115,594 | 108,486–128,193 | 0.49 | 1.56 | 0.95 | 16.6 | 0 |
| Polka | Node | 105,005 | 84,415–115,022 | 0.61 | 1.71 | 1.01 | 84.6 | 0 |
| Hono | Node | 101,981 | 93,409–107,017 | 0.63 | 1.62 | 1.02 | 97.4 | 0 |
| Fastify | Node | 97,336 | 83,572–110,252 | 0.59 | 2.37 | 0.97 | 100.3 | 0 |
| Express | Node | 73,432 | 61,442–83,023 | 0.80 | 2.62 | 0.97 | 96.0 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 196,124 | 143,484–223,065 | 0.31 | 0.75 | 0.89 | 2.2 | 0 |
| Bloodline | Blood | 168,743 | 158,492–190,974 | 0.37 | 1.32 | 0.88 | 2.5 | 0 |
| Axum | Rust | 155,550 | 122,015–160,689 | 0.41 | 0.94 | 0.97 | 3.9 | 0 |
| Gin | Go | 108,810 | 99,164–115,097 | 0.54 | 1.53 | 0.94 | 16.9 | 0 |
| Fastify | Node | 103,298 | 81,720–106,851 | 0.63 | 1.26 | 0.98 | 101.0 | 0 |
| Hono | Node | 99,564 | 90,697–104,762 | 0.64 | 1.70 | 0.97 | 97.7 | 0 |
| Polka | Node | 94,525 | 89,009–116,131 | 0.64 | 2.23 | 0.95 | 86.2 | 0 |
| Express | Node | 75,046 | 68,914–76,135 | 0.83 | 1.86 | 0.99 | 100.8 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 7 |
| Blust | 7 |
| Axum | 7 |
| Gin | 28 |
| Fastify | 82 |
| Hono | 64 |
| Express | 72 |
| Polka | 37 |
