| Route | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB |
|---|---|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 211,841 | 208,648–214,612 | 326 | 380 | 447 | 2.39 |
| Hello | plain | 209,723 | 208,418–212,424 | 329 | 377 | 448 | 2.25 |
| Hello | elysia | 201,120 | 199,566–201,266 | 296 | 421 | 581 | 65.34 |
| ID | bloodline | 207,026 | 199,118–208,654 | 327 | 386 | 465 | 2.41 |
| ID | plain | 210,562 | 208,574–214,456 | 325 | 382 | 448 | 2.25 |
| ID | elysia | 197,622 | 192,780–207,833 | 270 | 433 | 654 | 69.84 |
| Create | bloodline | 213,113 | 202,442–214,587 | 320 | 387 | 455 | 2.41 |
| Create | plain | 209,830 | 207,415–212,791 | 327 | 384 | 459 | 2.25 |
| Create | elysia | 176,036 | 161,152–176,609 | 329 | 475 | 747 | 76.11 |
| Order | bloodline | 205,998 | 205,761–211,298 | 325 | 391 | 470 | 2.39 |
| Order | plain | 209,974 | 209,471–212,772 | 323 | 387 | 457 | 2.25 |
| Order | elysia | 187,214 | 183,938–197,408 | 296 | 453 | 677 | 71.78 |

22,666,231 measured requests.

bloodline readiness median 4.20 ms, range 2.65–310.85 ms.
plain readiness median 2.99 ms, range 2.63–313.16 ms.
elysia readiness median 32.63 ms, range 31.52–57.39 ms.
