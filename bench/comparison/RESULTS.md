# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Bloodline | Blood | 185,708 | 79,214–203,430 | 0.36 | 0.65 | 0.96 | 2.4 | 0 |
| Blust | Blood | 183,286 | 122,590–210,427 | 0.32 | 1.41 | 0.82 | 2.2 | 0 |
| Axum | Rust | 162,900 | 93,208–177,928 | 0.41 | 0.59 | 0.97 | 3.9 | 0 |
| Gin | Go | 109,644 | 70,395–144,631 | 0.50 | 1.93 | 0.92 | 16.6 | 0 |
| Fastify | Node | 102,241 | 80,975–117,962 | 0.59 | 1.74 | 1.00 | 100.2 | 0 |
| Polka | Node | 95,515 | 79,332–120,875 | 0.58 | 2.38 | 0.93 | 84.5 | 0 |
| Hono | Node | 94,951 | 75,502–116,309 | 0.62 | 1.99 | 1.00 | 97.3 | 0 |
| Express | Node | 80,229 | 53,672–88,570 | 0.76 | 1.96 | 1.02 | 95.9 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 181,683 | 99,099–208,389 | 0.29 | 1.43 | 0.82 | 2.2 | 0 |
| Bloodline | Blood | 134,905 | 79,577–196,209 | 0.38 | 2.69 | 0.75 | 2.5 | 0 |
| Axum | Rust | 134,684 | 95,116–169,896 | 0.43 | 1.94 | 0.86 | 4.0 | 0 |
| Gin | Go | 116,674 | 74,271–135,988 | 0.51 | 1.67 | 0.96 | 16.9 | 0 |
| Fastify | Node | 102,931 | 66,686–115,724 | 0.62 | 1.48 | 0.98 | 101.0 | 0 |
| Polka | Node | 85,853 | 54,474–108,000 | 0.66 | 2.82 | 0.89 | 86.3 | 0 |
| Hono | Node | 73,261 | 68,791–115,350 | 0.67 | 4.57 | 0.84 | 97.6 | 0 |
| Express | Node | 69,033 | 59,714–74,389 | 0.83 | 2.87 | 0.95 | 100.2 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 7 |
| Blust | 8 |
| Axum | 7 |
| Gin | 9 |
| Fastify | 109 |
| Hono | 63 |
| Express | 66 |
| Polka | 39 |
