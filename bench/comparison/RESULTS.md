# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Bloodline | Blood | 211,356 | 192,758–228,339 | 0.31 | 0.48 | 0.97 | 2.4 | 0 |
| Blust | Blood | 209,522 | 193,354–219,634 | 0.27 | 0.60 | 0.91 | 2.2 | 0 |
| Axum | Rust | 172,603 | 158,284–173,720 | 0.38 | 0.47 | 0.98 | 3.8 | 0 |
| Gin | Go | 139,106 | 128,824–150,923 | 0.44 | 0.97 | 0.99 | 16.7 | 0 |
| Fastify | Node | 118,189 | 111,351–120,921 | 0.51 | 1.01 | 1.05 | 100.2 | 0 |
| Hono | Node | 110,489 | 108,288–119,705 | 0.55 | 1.03 | 1.05 | 97.3 | 0 |
| Express | Node | 85,649 | 83,990–87,825 | 0.72 | 1.41 | 1.04 | 95.7 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Bloodline | Blood | 205,196 | 198,383–217,164 | 0.35 | 0.49 | 0.96 | 2.5 | 0 |
| Blust | Blood | 202,103 | 172,914–216,727 | 0.30 | 0.59 | 0.91 | 2.2 | 0 |
| Axum | Rust | 170,598 | 159,614–173,938 | 0.38 | 0.47 | 0.99 | 3.9 | 0 |
| Gin | Go | 130,377 | 126,996–140,704 | 0.47 | 1.02 | 0.99 | 17.0 | 0 |
| Fastify | Node | 114,214 | 108,856–115,329 | 0.54 | 1.06 | 1.01 | 100.9 | 0 |
| Hono | Node | 107,044 | 106,963–109,370 | 0.57 | 1.09 | 1.01 | 97.7 | 0 |
| Express | Node | 77,624 | 73,899–80,179 | 0.80 | 1.55 | 1.01 | 100.1 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 6 |
| Blust | 6 |
| Axum | 6 |
| Gin | 7 |
| Fastify | 73 |
| Hono | 47 |
| Express | 59 |
