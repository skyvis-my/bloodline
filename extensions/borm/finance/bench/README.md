# Critical posting performance

From the Bloodline checkout, capture one complete JSONL stream and validate it before interpreting timings.

```sh
HP_WORKERS=4 HP_TRIALS=3 sh extensions/borm/verify.sh --bench > posting.jsonl &&
blood run extensions/borm/finance/bench/run.blood -- report < posting.jsonl
```

The harness starts a disposable PostgreSQL cluster and applies the same migrations as the recovery suite. It compiles a separate release client. Each trial gets a fresh database cloned from the migrated schema, a restricted hp_api login, and one process and connection pool per client. Each process completes 12 warm-up postings and waits for a start signal before 100 measured requests. Mode order rotates across trials. Use 1–16 clients and 1–30 trials. Even trial counts balance the mode order.

- **borm** calls hp.post_verified through the scoped Borm repository.
- **http** sends an in-process HTTP request through the synthetic guard, router, and Borm backend. No external authentication provider, TCP listener or TLS is timed.

Each trial uses independent account pairs, one shared debit account, a single shared instruction and key, or independent pairs with 1,000 already committed transfers pending delivery. No consumer runs during measurement. Warm-up and backlog rows count in the database checks and oldest event age. They are excluded from measured posting totals. Duplicate trials must have exactly one measured posting and all remaining responses must be replays.

Rates include the time from releasing clients until their output streams close. Per-request durations use the client's monotonic clock around the individual call. Each table entry is the median of the corresponding per-trial statistic. Waits count PostgreSQL log messages above the 5 ms diagnostic threshold. Shorter waits are invisible. A failed client, unrecognized response, missing sample, accounting mismatch or deadlock invalidates the run. The report also rejects a truncated trial matrix.

## Historical results from 28 December 2026

These runs predate the Borm runtime. They include a direct driver baseline removed from the current client. The report still accepts the original data format.

[Identity-aware run with migration 33](identity-pg18.jsonl) · [Earlier actor-based run](local-pg18.jsonl)

The identity-aware run overlapped other local builds and verification jobs. Use these timings to exercise the measurement workflow. The machine load changed between runs, so they cannot isolate the cost of the new checks.

PostgreSQL 18.7 (Homebrew), 4 clients, 3 trials per cell

| Load | Path | Requests/s | Postings/s | p50 ms | p95 ms | Waits >5 ms | Oldest pending ms |
|---|---|---:|---:|---:|---:|---:|---:|
| independent | pg | 1771 | 1771.4 | 1.026 | 6.301 | 3 | 332 |
| independent | borm | 2824 | 2824.1 | 0.745 | 4.236 | 0 | 206 |
| independent | http | 2733 | 2733.5 | 0.707 | 5.245 | 0 | 211 |
| hot | pg | 761 | 760.6 | 2.439 | 18.483 | 31 | 648 |
| hot | borm | 844 | 844.2 | 2.533 | 14.131 | 30 | 602 |
| hot | http | 986 | 985.8 | 2.108 | 15.243 | 25 | 540 |
| duplicate | pg | 3548 | 8.9 | 1.060 | 1.682 | 0 | 169 |
| duplicate | borm | 3210 | 8.0 | 1.134 | 1.892 | 0 | 183 |
| duplicate | http | 3589 | 9.0 | 1.010 | 1.529 | 0 | 178 |
| backlog | pg | 2789 | 2788.5 | 0.852 | 4.016 | 2 | 700 |
| backlog | borm | 2993 | 2993.1 | 0.850 | 4.355 | 2 | 755 |
| backlog | http | 2363 | 2362.8 | 1.069 | 6.612 | 5 | 943 |

The shared debit account reduced the median posting rate on every path. Across 14,400 measured requests, the ledger checks confirmed 10,809 new postings and 3,591 replays. With three short trials on a shared machine, differences between paths do not establish a ranking. The backlog workload also changes table size and cache state.

This closed-loop benchmark cannot establish service capacity, shared-pool saturation, external network latency or a deployment budget. Next measure scheduled arrival rates, admission failures, pool acquisition time, driver retries and queue drain rate on representative infrastructure.
