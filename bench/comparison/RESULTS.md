# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 222,395 | 146,676–262,595 | 0.26 | 0.53 | 0.90 | 2.3 | 0 |
| Bloodline | Blood | 199,011 | 164,137–220,662 | 0.36 | 0.49 | 0.97 | 2.5 | 0 |
| Axum | Rust | 167,466 | 144,611–212,424 | 0.39 | 0.47 | 0.98 | 3.9 | 0 |
| Gin | Go | 134,368 | 94,904–161,493 | 0.46 | 1.04 | 0.99 | 16.6 | 0 |
| Fastify | Node | 128,552 | 109,244–141,972 | 0.49 | 0.85 | 1.04 | 100.2 | 0 |
| Polka | Node | 123,324 | 110,452–147,563 | 0.48 | 0.81 | 1.05 | 84.5 | 0 |
| Hono | Node | 117,768 | 101,032–130,204 | 0.52 | 0.92 | 1.05 | 97.2 | 0 |
| Express | Node | 85,891 | 81,960–94,386 | 0.72 | 1.24 | 1.04 | 94.9 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 211,754 | 173,296–250,996 | 0.28 | 0.59 | 0.91 | 2.3 | 0 |
| Bloodline | Blood | 199,771 | 156,118–229,333 | 0.36 | 0.50 | 0.97 | 2.5 | 0 |
| Axum | Rust | 164,465 | 107,382–194,648 | 0.39 | 0.48 | 0.98 | 4.0 | 0 |
| Gin | Go | 128,681 | 75,473–146,755 | 0.48 | 1.06 | 0.99 | 16.9 | 0 |
| Fastify | Node | 124,019 | 110,445–129,909 | 0.51 | 0.88 | 1.01 | 100.8 | 0 |
| Hono | Node | 115,057 | 97,411–119,231 | 0.54 | 0.95 | 1.01 | 97.6 | 0 |
| Polka | Node | 100,513 | 67,314–135,380 | 0.63 | 1.14 | 1.00 | 86.1 | 0 |
| Express | Node | 78,156 | 74,733–90,458 | 0.80 | 1.42 | 1.00 | 100.6 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 7 |
| Blust | 7 |
| Axum | 7 |
| Gin | 7 |
| Fastify | 84 |
| Hono | 47 |
| Express | 60 |
| Polka | 35 |
