# Two-route benchmark results

IPv4 loopback, 64 keep-alive connections and five measured rounds. The table uses per-round medians.

## Plaintext · `GET /`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 199,010 | 193,137–199,587 | 0.27 | 0.61 | 0.93 | 2.2 | 0 |
| Bloodline | Blood | 195,826 | 167,542–200,445 | 0.27 | 0.61 | 0.92 | 2.5 | 0 |
| Axum | Rust | 177,870 | 169,828–184,848 | 0.34 | 0.63 | 0.98 | 3.8 | 0 |
| Gin | Go | 129,317 | 101,346–131,699 | 0.48 | 1.00 | 0.99 | 16.6 | 0 |
| Fastify | Node | 112,914 | 102,429–113,447 | 0.55 | 1.10 | 1.04 | 99.9 | 0 |
| Hono | Node | 110,184 | 46,853–112,769 | 0.56 | 1.12 | 1.05 | 96.8 | 0 |
| Express | Node | 84,680 | 78,808–85,537 | 0.72 | 1.45 | 1.04 | 94.6 | 0 |

## JSON · `GET /users/42`

| Server | Language | Median req/s | Range | p50 ms | p99 ms | Server CPU cores | RSS MiB | Failed |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Blust | Blood | 195,010 | 188,882–196,571 | 0.27 | 0.62 | 0.94 | 2.2 | 0 |
| Bloodline | Blood | 192,396 | 184,168–196,432 | 0.28 | 0.64 | 0.93 | 2.5 | 0 |
| Axum | Rust | 168,603 | 165,532–173,497 | 0.35 | 0.63 | 0.98 | 3.9 | 0 |
| Gin | Go | 126,286 | 103,941–127,768 | 0.50 | 1.00 | 0.99 | 16.9 | 0 |
| Fastify | Node | 108,560 | 97,138–109,422 | 0.57 | 1.15 | 1.01 | 100.5 | 0 |
| Hono | Node | 107,299 | 100,447–108,496 | 0.58 | 1.15 | 1.01 | 97.3 | 0 |
| Express | Node | 77,765 | 67,855–80,787 | 0.81 | 1.55 | 1.01 | 100.3 | 0 |

## Startup (process start to first response)

| Server | ms (median) |
|---|---:|
| Bloodline | 6 |
| Blust | 5 |
| Axum | 5 |
| Gin | 6 |
| Fastify | 73 |
| Hono | 47 |
| Express | 58 |
