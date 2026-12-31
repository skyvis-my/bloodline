# PostgreSQL workload budgets

Set one budget for the query workspace shared by participating services on the same PostgreSQL database. Subtract shared buffers, OS needs, connection overhead, maintenance, replication, ungoverned queries and a safety margin first. Keep the default disabled until you have measured the workload. The 4096 MiB example is a test configuration.

## Use it

For native commerce, set `BORM_WORKSPACE_MIB` on the server and workers. Run the full local trial with `BORM_WORKSPACE_MIB=4096 sh examples/commerce/run.sh verify`. Unset it to restore the existing database settings on restart. Invalid values fail startup. The admin server and worker transactions that use Critical participate. Queries outside those transactions do not.

For a Critical application, configure the existing pool once.

```blood
let budget = borm_db.Budget.new(4096).get()?
let pool = borm_db.Pool.open(config, 8, 250, .Some(budget))?
defer pool.close()
```

Critical maps reads to Lookup, unkeyed writes and refreshes to Command, and keyed writes and replay probes to Critical. Task delivery uses Command. Admission failure returns Unavailable before business work. For custom transactions use `db.start(.Search, tenant, true, 250, 2000)?` and handle false as unavailable. Keep the verified tenant and workload selection server-owned.

For a generated Borm service, scope the existing transaction to the verified identity.

```blood
let budget = bloodline_borm.Budget.new(4096).get()?
let gate = budget.for_work(.Search, ctx.identity())
provide { bloodline_borm.Transactions, bloodline_borm.Governed(pool, gate) } {
    // Run your existing bf_transactions.transaction here.
}
```

Governed rejects autocommit and scripts. Map Busy to a bounded retry policy or a temporary refusal. Keep a single pool per service and bound its size and acquire timeout. A permit reserves an estimated share of query workspace only. A saturated connection pool can still delay critical traffic. Reserve connection capacity separately where required.

## Size and verify

| Profile | work_mem | Max workers per gather | Budget share | Slots at 4096 MiB |
|---|---:|---:|---:|---:|
| Lookup | 1 MiB | 0 | 1/8 | 128 |
| Command | 2 MiB | 0 | 1/8 | 64 |
| Critical | 4 MiB | 0 | 2/8 | 64 |
| Search | 8 MiB | 1 | 1/8 | 8 |
| Reporting | 32 MiB | 2 | 1/8 | 1 |
| Batch | 64 MiB | 2 | 2/8 | 1 |

The estimate allows two concurrent hash operations per process with a hash multiplier of two, including the leader. More complex plans can use more memory. Each class has at most 128 permits. A tenant can hold up to half, rounded up. With a single permit, requests contend for that slot. Zero slots refuse the class. Inspect `budget.profile(job).slots` before deployment. Budgets accept 128 through 1048576 MiB.

Each admitted transaction uses one extra statement to acquire two nonblocking transaction advisory locks and set local options. Reserve the two-integer advisory lock family with first keys 1486200256 through 1486201600 for Borm. Hash collisions can cause additional refusals. Use consistent settings across replicas connecting to the same primary. Separate databases and read replicas have independent lock managers. Allow headroom for lock table usage. Commit, rollback and disconnect release permits. A smaller budget affects new admissions only.

## Measure and adjust

Run `sh extensions/borm/verify.sh --workloads` on PostgreSQL 18 with pg_stat_statements available. This creates a disposable cluster, exercises both generated packages, and compares two profiles on the same sort. The reported microseconds are total PostgreSQL execution time over 20 calls. The fixture does not estimate production throughput.

For optional monitoring, enable pg_stat_statements in public on PostgreSQL 18. Use an idle session or a monitoring pool with the same database role. Take two `sample(query_id)?` readings for the same top-level query, then call `after.window(before)`. Missing statements, resets and empty windows need fresh samples. Only counters and a query ID leave PostgreSQL. The monitor needs no access to other roles' statements.

Pass the window and a mean execution target in microseconds to `budget.adjusted(window, target_us)`. Use the returned budget for subsequent admissions. With 20 or more calls, exceeding the target halves noncritical admission. A clean window below half the target restores the initial allowance. A spill within target recommends benchmarking. Schedule sampling outside requests. The example does not run a background controller or change a running pool automatically. Coordinate policy changes across processes. Compare throughput, p95/p99 latency, refusals, WAL, cache reads, temporary writes and peak memory on representative data before promotion. Revert to the previous budget on regression.

## Table maintenance

Generate a migration with `Storage.Inventory.migration("public", "inventory_level")` in the installed adapter namespace. The result is optional SQL for the migration owner to review. Supported profiles cover Ledger, Inventory, Sessions, Receipts, Outbox, Catalog and Audit. They adjust fillfactor and vacuum or analyze thresholds. Only simple lowercase identifiers are accepted. Save existing reloptions for rollback. Schedule ALTER TABLE with a bounded lock timeout. Existing pages need subsequent writes or a separately planned rewrite to reflect a new fillfactor.

Index keys, retention, partitioning, compression and replica routing require workload-specific evidence and remain explicit schema and deployment decisions.

## Further reading

[OpenAI's PostgreSQL account](https://openai.com/index/scaling-postgresql/) describes connection pooling and targeted load shedding under production incidents. See also [PostgreSQL memory settings](https://www.postgresql.org/docs/18/runtime-config-resource.html), [transaction-local settings](https://www.postgresql.org/docs/18/sql-set.html) and [statement statistics](https://www.postgresql.org/docs/18/pgstatstatements.html).

## Page through a tenant's records

For database lists use `Chain.cursor_service<C,H>()` on a protected route.
Implement `bloodline.CursorPrepare<C>` on `H` to pass the verified identity and
validated `CursorWindow` to `bloodline.Backend.execute`. Keep database effects in
the backend. For an in-memory response, `Chain.cursor<C,H>()` passes the same
window to a typed handler. Both paths authorize before validating the query.
See the [live example](../../tests/runtime/cursor_http.blood) and run
`sh extensions/borm/verify.sh --workloads` for the HTTP and PostgreSQL checks.

The only query arguments are an optional
`limit` (default 20, range 1–100) and a single optional `cursor` (up to 2048 bytes).
Use the window limit in `Page.new` and pass the window cursor to
[`Page.list`](starter/README.md#cursor-pagination-for-lists). This primary read
fetches one extra row and returns items and an optional next cursor without a count.
Use two non-null ascending integer or text keys with a unique tie-breaker.
Keep the same verified identity, bound filters, order and limit across pages.
Reapply authorization on each request. Signed boundary values remain readable.
Concurrent writes can change later pages, so use immutable ordering keys.

Use `page.index("public","events")` to render a candidate concurrent index for review. Check for equivalent indexes and measure write cost before running it outside a transaction. The CLI never applies recommendations.

For internal stale-tolerant reads only, the lower-level `Page.fetch` accepts typed boundary values. The first pool is primary. Pass a separate read pool as the second argument only for stale-tolerant lists. By default the primary handles reads. An optional final `ReplicaHealth` argument permits replica reads when measured lag plus sample age fits the server's freshness bound. Use the same monotonic clock for the observation and request. The caller supplies trusted evidence for that replica. Stale or missing evidence routes to primary. An error after selecting a replica propagates to the caller. Keep all command decisions, authority checks and read-after-write requests on primary.

## Limit contention and repeated work

- `pool_size(max_connections,reserved,pools)` returns a conservative per-pool share. Include rollout overlap, autoscaling maximum and workers in the count. Set separate caps for each host. This calculation does not discover application instances.
- Critical's command runner checks local capacity before checkout when a budget is configured. Governed checks before beginning the pooled transaction. At four or more connections, ordinary work leaves one connection available for critical requests. Tenant limits apply within each class. Direct pool users count only toward the underlying pool limit.
- With workload admission enabled, sustained checkout delays reduce ordinary concurrency. Healthy windows restore it gradually. Critical traffic retains reserved capacity. Local meters use up to eight shards per pool.
- Keep prepared statements off (the default) for transaction poolers without statement support. For stable sessions, set the fourth argument of `Pool.open` to a per-connection cache size of 1–128. Only parameterized statements up to 4096 bytes qualify. Drain work and call `pool.invalidate_statements()` after schema changes.
- Use `ctx.related(move query, tenant, key, ids)` for already authorized parent references. It preserves visibility predicates, binds the tenant and deduplicates up to 1024 input IDs into at most 100 distinct integer keys. Empty input matches nothing.
- For exports, mount the bounded path once with `serve_downloads(port,deadline_ms)`. It listens on loopback, reads one request head per connection under that deadline and calls your `DownloadHandler`, which receives the request and the socket. The framework opens no files, so the handler is the only authorization point and must decide before it writes.
- Release each page's connection before sending records with `Download.write_json`. It checks the request budget and writes NDJSON with a default 65536-byte record limit including the newline. Bound field sizes at the source since each record is encoded before the size check.
- Return `DownloadType.Attachment {filename,media}` to add `Content-Disposition` and set the response type. Names must be printable ASCII up to 200 bytes, free of `/ \ : ; ? * < > " |` and of leading or trailing spaces, and not `.` or `..`. Media must be printable ASCII up to 128 bytes and contain `/`; parameters such as `; charset=utf-8` are kept. An unsafe name or media is refused before any byte of the reply is sent, so the connection gets the plain 400 refusal; transliterate non-ASCII names at the source.
- Metered transactions allow 32 application operations for Lookup, 64 for Search and Reporting, 128 for Command and Critical and 512 for Batch. Lookup and Search also refuse a seventeenth consecutive identical statement template up to 4096 bytes. This detects a common N+1 pattern. A refusal prevents commit. SQL performed inside database functions is outside this count.
- For a hot row, call `pool.try_hot(tenant,resource)` on the Critical pool before acquiring a connection. On success immediately register `defer pool.end_hot(tenant,resource)`. Keep database version checks and locks. The local guard cannot serialize other processes.
- The Redis project starter allows one concurrent refresh for a tenant and project per process. Competing refreshes return unavailable. Cache hits still use the existing cache. Bypass and invalidation paths retain their existing behavior.
- Use `BatchWindow.new(max_rows,target_us)` for independently committable work. Read `limit()` before selecting a chunk and call `observe(elapsed_us,contended)` after each attempt. The next limit halves on contention or an overrun and grows gradually after a fast batch. Never split an atomic business action.

## Check query plans in CI

Capture a single PostgreSQL plan in a disposable database using `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`. ANALYZE executes the statement. Use representative data and avoid production writes. Treat the input file as sensitive.

```sh
./bloodline-cli db analyze plan.json
./bloodline-cli db explain plan.json
./bloodline-cli db recommend plan.json
./bloodline-cli db verify plan.json 100
./bloodline-cli db benchmark
```

Verification exits 1 for execution above the millisecond budget (default 100), temporary writes, more than 1000 discarded rows or scan rows above 1000 plus 100 times the returned rows. Exit 2 indicates invalid input. These are list-query heuristics. Large analytical scans need independent acceptance criteria. The benchmark creates a temporary PostgreSQL cluster and compares offset and cursor results, including tenant isolation and duplicate sort keys. A second database exercises replica selection without streaming replication.
