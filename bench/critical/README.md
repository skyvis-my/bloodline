# Critical HTTP benchmark

Always report the raw Blood PostgreSQL baseline alongside Critical. Use `--low` for matched transactions. It alternates raw-first and Critical-first rounds on one disposable cluster. Both paths use the same tables, indexes, grants, client counts, keys, cache setting and durability. Each client processes its partition of 4,096 commands, then reads their receipts.

A successful stock state write uses three driver calls in one transaction. BEGIN precedes one parameterized statement containing the locked grant, receipt reservation, optional business claim, versioned update, audit and outbox. COMMIT follows validation of the result and deadline. Both arms use the same SQL literal. Reads use BEGIN, locked grant lookup, receipt lookup and COMMIT. After each pair the runner compares normalized SQL and requires 4,096 calls for every statement, including BEGIN and COMMIT. Untimed HTTP probes verify stale versions, replay, changed intent, duplicate business IDs, revoked permissions and rollback on a forced outbox constraint failure.

Use comparison.txt for pooled throughput and low.txt for individual rounds. Both clients record elapsed nanoseconds and monotonic start and end timestamps, converted to microseconds in low.txt. Throughput includes client startup and output. The raw client uses one direct sql.pg pool per process and reconnects at the read boundary. Critical keeps a shared pool across phases. The gap includes HTTP, client, pooling, Borm and policy work. The raw success path is a benchmark fixture and cannot replace Critical's replay, authorization or recovery behavior.

Other HTTP modes retain the single-statement reference in floor.txt. This measures a hot counter update or lookup, not equivalent transaction throughput. PG_SECONDS controls each reference phase (default 5 seconds, range 1–600). The --unlimited cluster allows 210 connections for up to 192 raw clients. The standalone --driver mode also runs pgbench.

Run `sh bench/critical/run.sh` from the repository root with Blood 0.0.29, curl, OpenSSL and PostgreSQL 18 (set PG_BIN for another binary directory). The runner builds release executables in a disposable generated project, seeds a local database and prints the results directory. Only use these providers in the benchmark.

Each stage handles GET /projects/item/state/status on loopback with the same credentials, request key, business ID and version. The core control uses a fixed actor in a locked Bloodline route. Guard adds Critical authorization with a fixture identity and resource policy. Schema adds closed response validation. Command adds Critical's command preparation and decision handling with a fixed receipt. Borm replaces the stub with a PostgreSQL transaction, locked grant check and receipt lookup. Full uses the normal Critical server with admission, deadlines, quota and a silent observer.

Each stage runs 20 times with order reversed on alternating rounds. One serial curl client makes 110 requests per process over reusable connections. Every response must be HTTP 200 with the exact confirmed JSON. The first ten warm the process and pool. Summary columns are stage, measured count, p50, p95 and p99 in microseconds, using pooled nearest ranks of curl time_total. Raw files include warmups.

Compare distributions. Small differences can reflect host scheduling or client overhead. The default mode measures single-client read latency.

## Concurrent reads and writes

Run `sh bench/critical/run.sh --throughput` with zsh and parallel-capable curl. The generated server uses an eight-connection Borm pool. The benchmark identity provider accepts a synthetic tenant header only in the disposable executable. Never install it in an application.

Each of four rounds reverses the previous stage order. At each client limit (1 and 4), curl sends 256 POST requests for different tenants and then 256 GET requests for their receipts. Every mutation uses version 1, a business ID and a tenant-scoped idempotency key. This measures independent writes, not contention on one resource. The first four stages simulate success. Only Borm and full Critical perform database work. Both require exactly 256 version increments, receipts, audits, outbox events and business claims per batch. Every response body and status is checked.

The PostgreSQL stages compare project table fillfactor 100 and 80 on freshly populated tables. Only the temporary benchmark database changes. The real pool, transaction boundaries, grant checks, durability and full server quotas stay enabled. Read batches follow writes and benefit from a warm pool.

The output directory contains per-request HTTP codes and seconds, `rates.txt` with batch rates, and `summary.txt` with mean whole requests per second. Wall time includes curl startup, parallel transfers and writing responses. Setup and verification are outside the timed region. This is short-run client-observed throughput, not a server saturation limit.

## Sustained full Critical load

Run `sh bench/critical/run.sh --sustained` with curl 8 or later. The release server uses the example's parallel worker factory on loopback with 40 workers and 40 Borm pool slots. At 8, 16 and 32 clients, each phase sends 65,536 requests across 1,024 tenants and 4,096 synthetic identities. Each client reuses its connection. Each identity writes 16 independent projects. A second phase retrieves those receipts. The server restarts between client levels. Quotas, deadlines, locked database grants, version checks, business claims and durable commits stay active.

The runner checks each response and counts project changes, receipts, audit rows, outbox events and business claims. `load.txt` shows wall-clock seconds, requests per second and latency percentiles in microseconds. The client count is a concurrency limit. Connection files count open PostgreSQL sessions after the batch, including idle connections. The dispatch plan checks the queue lookup against a populated outbox.

- `STAGE_LEAN=1` tests the optional legacy-index retirement on the temporary database and verifies restoration after the last phase.
- `STAGE_SOAK=1` runs 32 clients at up to 32 requests per second each for about 64 seconds per phase. This measures stability at a fixed offered load. Leave it unset for an unpaced run.
- `STAGE_SERIAL=on` reproduces the single HTTP worker control with the same pool budget.

Use the same host and client levels for comparisons. Client scheduling, connection distribution and other host activity can change the results. These are independent-key workloads with local quotas and a local PostgreSQL instance.

## Unpaced saturation

Run `STAGE_LEAN=1 sh bench/critical/run.sh --unlimited` for 64 and 128 concurrent clients, with separate write and receipt-read phases. Set `STAGE_WORKERS` to change the default of 32 HTTP workers and `STAGE_SECONDS` to change the 60-second minimum per phase. The pool has 40 slots. Omit `STAGE_LEAN` to retain the legacy index. This mode does not use the client rate setting from the paced test.

The runner removes command quota charging only in the disposable loopback build. The production package has no quota override. The benchmark retains live grant checks, deadlines, capacity guards, Borm transactions, audit and outbox inserts, business claims and PostgreSQL durability. These results describe unthrottled capacity, not a production quota setting.

Each client owns 256 projects and repeatedly toggles their state using the next version and new idempotency and business keys. The read phase queries each project's first receipt. Clients independently launch another batch as soon as the previous one finishes until the deadline. The last batch drains completely. Throughput includes client startup, batch boundaries and drain time. There is no pacing delay. This closed-loop workload uses independent projects and does not simulate contention on a single hot key.

`results.txt` reports only valid HTTP 200 responses with the expected outcome as goodput. Invalid outcomes are counted separately and cause the run to fail. A transport failure aborts the run. Latency columns use curl transfer time in microseconds. The evidence files contain the total version increments, incorrect state parity count, and receipt, audit, outbox and business claim counts. A successful run requires all four counts and total increments to equal successful writes, with zero parity errors.

## Write saturation at 128 and 192 clients

Run the baseline and candidate sequentially on the same idle host. Each command builds a fresh loopback server and disposable PostgreSQL cluster. Allow space for several GB of WAL, the data directory and raw client output.

```sh
STAGE_LEAN=1 STAGE_WRITES_ONLY=1 sh bench/critical/run.sh --unlimited
STAGE_LEAN=1 STAGE_WRITES_ONLY=1 STAGE_WRITE_HEAVY=1 sh bench/critical/run.sh --unlimited
```

The write-only mode runs 128 and 192 clients for a minimum of 60 seconds each with no client pacing. Both commands keep 40 database slots and remove the optional legacy pending index in the temporary cluster. The baseline runs 32 HTTP workers. The write-heavy preset runs 20 and loads [write-heavy.conf](write-heavy.conf) into the temporary cluster. Set `STAGE_WORKERS=32` with the preset to measure the database settings in isolation.

The preset budgets 512 MiB of shared buffers and 4 GiB for the PostgreSQL WAL checkpoint target. WAL can exceed that target. Check memory, free space, recovery objectives and checkpoint logs before trialing this configuration elsewhere. Keep fsync, synchronous_commit and full_page_writes enabled. Compare `postgres-settings.txt`, `postgres.log`, `settings.txt`, `results.txt` and both evidence files. The last batch drains before measurement stops. Goodput includes client process startup. Per-request latency includes the HTTP transfer but excludes the gaps between client batches.

Use this as a host-specific tuning experiment. In the generated application, `HP_HTTP_WORKERS` and `HP_POOL_SIZE` also constrain admission. The unpaced fixture deliberately keeps the admission budget fixed while varying worker count. Production quotas and the status reservation still apply in the generated application.

## High-concurrency writes

Use the same machine and run these commands sequentially. Both run unpaced writes with 128 and 192 clients, without a read phase. Both omit the optional legacy outbox index in the disposable database.

```sh
STAGE_WRITES_ONLY=1 STAGE_LEAN=1 sh bench/critical/run.sh --unlimited
STAGE_WRITES_ONLY=1 STAGE_LEAN=1 STAGE_WRITE_HEAVY=1 sh bench/critical/run.sh --unlimited
```

The baseline uses 32 HTTP workers and PostgreSQL defaults. The optional write-heavy profile uses 20 HTTP workers, 40 database slots, 512 MiB of shared buffers and a 4 GiB WAL checkpoint target. The latter is a soft limit. Budget additional disk space for WAL, data, indexes and logs. To isolate database changes, run the second command with `STAGE_WORKERS=32`. The runner records PostgreSQL settings and checkpoint logs. Confirm that fsync, full-page writes and synchronous commit remain enabled.

Compare successful writes per second and p50, p95 and p99 across repetitions. Reject any run with failed responses or mismatched database counts. Check for unrelated CPU and disk activity. A batch already started runs to completion, so severe contention can make the elapsed time substantially longer than 60 seconds.

The profile applies only to the temporary benchmark cluster. The generated application exposes `HP_HTTP_WORKERS` and `HP_POOL_SIZE` for equivalent deployment trials. Its admission budget follows the smaller value and reserves status capacity. Keep production quotas and deadlines enabled. The database settings in [write-heavy.conf](write-heavy.conf) need a separate capacity and recovery review for the target PostgreSQL instance.

## Native PostgreSQL reference

Run `STAGE_WRITE_HEAVY=1 sh bench/critical/run.sh --driver` on a quiet machine with PostgreSQL 18 and pgbench. Each client owns one row in a small logged table and repeatedly increments a non-indexed column in autocommit mode. The runner measures Blood's native sql.pg driver with statement caching off and on, followed by pgbench in prepared mode. Each Blood process uses one persistent connection. pgbench uses one thread per client. There is no HTTP server, Borm query builder or Critical coordinator in the timed loop.

The default is 30 seconds per arm at 1, 20 and 40 clients. For longer comparisons set `PG_SECONDS=180` and repeat the test, optionally setting `PG_LEVELS="20 40"`. All arms run serially in one disposable database. The report includes process startup and drain time. The runner verifies that every client updated its row and that total committed increments match the client counts. Compare `floor.txt` with the pgbench logs, host load and PostgreSQL settings. This reference measures independent single-row commits. It does not predict a ceiling for commands that lock grants and emit multiple evidence records.

For a separate Critical comparison, set `STAGE_PREPARED=16` in the high-concurrency write command to request a bounded Borm statement cache on each pool connection. The default is zero. Never mix direct-driver runs, builds or other saturation tests with a timed arm. A temporary cluster isolates the data only. On a shared host, check CPU, disk pressure and checkpoint logs before interpreting differences.

## Low concurrency and transaction timing

Run `STAGE_WRITE_HEAVY=1 sh bench/critical/run.sh --low` with PostgreSQL 18 and pg_stat_statements available. The disposable cluster collects planning and execution times. Each of two opposite stage orders uses 1, 2, 4, 8 and 16 persistent native Blood HTTP clients against 20 workers. Each phase includes startup and runs 4,096 independent writes followed by 4,096 reads. The runner checks every response and verifies database counts after each live stage. Quotas remain enabled.

In low.txt, throughput uses elapsed wall time including process startup and gaps between requests. The native HTTP client checks each status, Content-Length and exact body. Curl is used only for untimed probes in this mode. The per-round steady.txt rates exclude the first 1/16 of each client’s work and use the earliest remaining start and latest finish across clients. Combine equal-size rounds using the harmonic mean for throughput. Each sqlstats file records calls, total planning ms, total execution ms, WAL bytes and SQL for the application role.

Add `STAGE_TRACE=1` to run only full Critical with one serial client and listener. Each server log records call name and elapsed nanoseconds around the Borm Session methods. Logging occurs outside each interval and adds request overhead. Compare these intervals with the same traced run. PostgreSQL statement times overlap them and omit some transaction and protocol work.

For a focused write profile on macOS, run
`STAGE_QUIET=1 STAGE_FULL_ONLY=1 STAGE_WRITE_HEAVY=1 STAGE_WORKERS=16 STAGE_PREPARED=16 STAGE_LEAN=1 sh bench/critical/run.sh --low`.
The quiet check samples CPU idle time with macOS top before launching each server, records samples in idle.txt, and stops after 90 unsuccessful samples below 75% idle. It cannot reserve the machine during a phase. Lean mode removes only the legacy tenant/request-key pending index in the disposable database. Keep that index on systems with custom queries that need it. For every live HTTP stage a fresh command with an obsolete version must return HTTP 412 after timing. Counts must still match exactly after rollback.

## Single-call state comparison

On macOS run
`STAGE_SINGLE=1 STAGE_FULL_ONLY=1 STAGE_WRITE_HEAVY=1 STAGE_WORKERS=16 STAGE_PREPARED=16 STAGE_LEAN=1 STAGE_QUIET=1 sh bench/critical/run.sh --low`.
The disposable database installs the optional invoker function and grants EXECUTE to the restricted test role. The low-concurrency sweep runs three arms in both orders. In low.txt, raw uses Blood sql.pg directly, three uses the previous three-call Critical transaction, and full uses Critical with the single-call write enabled. Both raw and full send the same parameterized function call with an implicit transaction. The three-call control remains available in low.txt. The matched raw and full rates appear in comparison.txt. The read path is unchanged.

The runner checks for one top-level SQL statement per write in both single-call arms and three statements in the control. PostgreSQL still executes the grant, reservation, optional business claim, update and evidence work within the function. An untimed delayed outbox insert tests expiry and rollback in the disposable database. Two concurrent requests then race to restore a project without a business ID. Exactly one change and one replay must result.

## Native HTTP transport trials

The low-concurrency runner builds both clients in release mode. By default each HTTP connection has one request in flight. Set STAGE_PIPELINE to 2, 4, 8 or 16 to send independent requests in bounded HTTP/1.1 batches. Latencies include each response’s wait behind earlier requests in the batch. Raw PG stays sequential per client. Compare these as equal connection counts, with different outstanding work.

For a bounded upstream pool use STAGE_DEDICATED=1 and STAGE_LOCAL=1 with 20 workers. This assigns one persistent connection and a two-slot local database pool per worker. Keep spare workers for readiness probes. Use STAGE_SINGLE=1 STAGE_FULL_ONLY=1 STAGE_PREPARED=16 STAGE_WRITE_HEAVY=1 STAGE_LEAN=1 for the single-call comparison. The temporary server checks permissions before starting workers.

Reproduce the dedicated write-throughput trial on macOS from the repository root.

```sh
STAGE_SINGLE=1 STAGE_FULL_ONLY=1 STAGE_PREPARED=16 STAGE_WRITE_HEAVY=1 \
STAGE_LEAN=1 STAGE_WORKERS=20 STAGE_LOCAL=1 STAGE_DEDICATED=1 \
STAGE_QUIET=1 STAGE_PIPELINE=16 sh bench/critical/run.sh --low
```

Repeat with STAGE_PIPELINE=1 for the one-outstanding-request control. Each HTTP latency sample starts at batch construction and ends when that response is checked. Neither this throughput profile nor the lean index setting is a general deployment default.

### Sequential comparison

Run one client with one outstanding request over a persistent TCP connection.

```sh
STAGE_SEQUENTIAL=1 STAGE_PIPELINE=1 STAGE_SINGLE=1 STAGE_PREPARED=16 \
STAGE_WRITE_HEAVY=1 STAGE_LEAN=1 STAGE_SERIAL=on \
STAGE_QUIET=1 sh bench/critical/run.sh --low
```

Sequential mode rejects pipelining and tracing. It compares raw Blood PG and
full Critical in both orders, skipping the historical three-call arm. Each arm
writes 4,096 distinct resources and then reads their status. The untimed race
probe uses two connections after the measurements.

Use steady-comparison.txt for the sequential throughput target. It pools the
two equal-sized timed samples per arm after discarding the first 256 requests
of each run. It includes gaps between requests. The separate comparison.txt
includes client startup and connection establishment. Both reports show raw
requests/s, full requests/s, and full as a percentage of raw. Check low.txt
for per-round latency in microseconds and idle.txt for host conditions.

### HTTP over a Unix-domain socket

```sh
STAGE_UNIX=1 STAGE_SEQUENTIAL=1 STAGE_PIPELINE=1 STAGE_SINGLE=1 \
STAGE_PREPARED=16 STAGE_WRITE_HEAVY=1 STAGE_LEAN=1 STAGE_QUIET=1 \
sh bench/critical/run.sh --low
```

The native Blood client opens one persistent HTTP/1.1 connection to a socket
inside the private temporary directory. The health and correctness probes use
that socket too. The raw client still connects directly to PostgreSQL. The
server uses Blood's single-threaded BoundServer.run_unix and Exchange.FromApp.
The worker count in host.txt applies only to parallel TCP runs.

Blood 0.0.27 lowers the shared Linux io_uring branch even for a Unix listener
on macOS. Its ownership check rejects the control-service call after the loop
in serve_exchange_uring_core. The Unix build copies the pinned HTTP package
into the disposable workspace and applies http-0.0.27.patch, separating the
loop's mutable borrows from shutdown and resource release. This keeps the
ownership verifier enabled and leaves the shared package cache unchanged.
The build uses the offline lock resolver. Recheck the unpatched server before
upgrading the pinned HTTP package. The TCP build uses the original dependency.

### Repeated sequential latency trial

```sh
STAGE_ISOLATED=1 STAGE_ACTIVE=1 STAGE_UNIX=1 STAGE_SEQUENTIAL=1 \
STAGE_PIPELINE=1 STAGE_SINGLE=1 STAGE_PREPARED=16 STAGE_WRITE_HEAVY=1 \
STAGE_LEAN=1 sh bench/critical/run.sh --low
```

The isolated profile starts a disposable PostgreSQL instance and runs the
clients serially. Each of three repeats uses raw, full, full, raw order, resetting
the five business tables before each arm. The macOS host must report at least
93% CPU idle twice consecutively before each arm. A 90-sample timeout aborts
the trial. The gate does not reserve cores or prevent mid-run interference.
Use idle.txt and low.txt to review noise. The repeats.txt report checks 95%
separately for each operation in each repeat using steady throughput.

Active mode is an opt-in local latency experiment. It installs a small Unix
listener in the temporary HTTP package. It uses the native App dispatcher,
Unix accept and reactor timers directly. This path has no Exchange loop and
does not need the io_uring patch. The server polls for up to 20 microseconds
after dispatch. The native client spins for the first 80 microseconds, then
tries nonblocking reads until 170 microseconds before falling back to timed
polling. This trades CPU for latency and imposes an 80 microsecond floor on
observed latency. Do not use it for faster workloads. Both clients buffer
timestamp pairs until the measured loop ends. Startup-inclusive rates also
include formatting and writing those samples.
