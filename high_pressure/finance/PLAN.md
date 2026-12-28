# Bloodline High Pressure and Critical implementation plan

## Decision and scope

Keep Bloodline usable with HTTP alone. High Pressure adds application wiring and optional persistence. Critical selects a stricter set of capabilities for financial mutations. Both consume the same Borm adapter. Keep the adapter in Bloodline, the SQL compiler and transaction semantics in Borm, and institution-specific permissions, limits and accounting rules in application modules.

Start with an internal, single-currency transfer. Its maker submits an immutable instruction. A different actor approves the details. Only the maker can post it. This deliberately small workflow exercises atomicity, concurrency, replay and delivery across the whole stack. SkyConnect is a design reference. Its guest aliases, invoice rules, payment uniqueness and seller authority remain application concerns. No SkyConnect migration is part of the first release.

**Current boundary:** a local reference implementation in this directory. The HTTP routes use injected guards and typed stores. In-process tests supply synthetic stores. Generated servers wire Borm adapters to PostgreSQL. The profile validator checks declared capabilities. It cannot certify deployed controls. No production listener, identity provider, external payments or automatic migrations are enabled.

## Dependency and release sequence

| Milestone | Depends on | Owner | Exit evidence |
|---|---|---|---|
| 0. Compatibility | None | Core and developer tools | Default starter and routes unchanged, optional workspace builds |
| 1. Transaction adapter | 0 | Bloodline integration and Borm | Scoped repository, rollback and post-commit reads against real PostgreSQL |
| 2. High Pressure starter | 1 | CLI | Fresh generated project builds, migrates twice and serves a protected feature |
| 3. Critical posting | 1 | Financial reference application | Balanced immutable postings, overdraft race and receipt replay |
| 4. Authority and isolation | 2, 3 | Application and platform | Live membership recheck, segregated roles and tenant tests |
| 5. Recovery and delivery | 3, 4 | Borm, worker and operations | Disconnect, crash, redelivery and reconciliation drills |
| 6. Qualification | 2–5 | Release engineering | Signed evidence for supported versions and deployment topology |

See the [local verification record](README.md) for evidence across milestones 0–5. The following sections describe the target design and remaining release gates. Milestone 6 requires institution-specific qualification.

## 0. Preserve minimal applications

- Keep SQL dependencies and capability grants out of the core package. Reuse guarded service routes, Locked registration and the existing Backend service. Keep the process-local revision backend restricted to its current use.
- The generator and test harness snapshot Borm at the commit in borm.rev. External packages are locked. Pin the Bloodline source revision in CI before publishing.
- Capture the current starter's dependency graph, route inventory, release size, startup time and HTTP benchmark. Compare these artifacts after CLI changes. Reject any default SQL dependency, newly public route or unexplained regression. Test the default starter without PostgreSQL installed.

## 1. Borm integration

1. The starters share one bounded bloodline_borm pool across parallel HTTP workers. Only runtime/driver.blood accesses the underlying driver. The --borm check rejects direct driver imports and calls in the application and starter sources. Each worker gets fresh Borm transaction state. Pool closure follows server return. Next qualify signal-driven draining, worker deadlines and reserved capacity across replicas.
2. Require a transaction Scope for posting, approval, instruction creation, receipt resolution, outbox leasing and reconciliation. Reject a direct connection scope before issuing SQL. Build typed reads with bf_select and the instruction insert with bf_mutations. Use bf_expressions for verified routines and readiness checks. Import rendered statements and ordered parameters through bf_transactions.Sql.import to retain the transaction scope. Exercise queries on the same connection through commit or rollback. The recorder test in hp/scope_tests.blood verifies that all nine repositories reject a direct connection scope before any query reaches the driver.
3. The prototype prepares an internal JSON value from verified context through service_route. It belongs to one dedicated Backend. Before mounting multiple command families, introduce a typed command envelope and explicit operation registry. Never log or accept the prepared representation as a client credential. Keep authorization ahead of replay.
4. Run `sh high_pressure/verify.sh --borm` to check builders, typed stores, HTTP behavior, generated builds and route policies without a database. The current builders are authored in Blood. Schema-driven code generation remains a separate milestone. Prove generated mutation plus handwritten query rollback together before enabling code generation. Do not open a second pool for raw SQL.
5. Add schema version and capability checks at startup. Refuse Critical on a batch-only driver, mismatched dialect, absent constraints, missing grants or a missing outbox. Keep D1 batch semantics separate. Qualify MySQL and SQLite independently.

## 2. High Pressure developer experience

The checkout supports these commands. Use --dry-run before new to preview a PostgreSQL project.

```sh
bloodline-cli new hello
bloodline-cli new inventory --with borm --db postgres
bloodline-cli new sky --profile high-pressure --db postgres
bloodline-cli new bank --profile high-pressure --critical --db postgres
```

- Fresh project generation includes local source snapshots, provider wiring, SQL, configuration and a guarded sample. Existing destinations are refused. Next add in-place module installation with conflict detection, a full manifest preview and repeatable no-op behavior.
- Add a transaction-enabled slice template with contract, handler, rules, repository, domain tests and integration tests. Keep DTOs independent of persisted rows. Allow guarded read-only features without a write transaction.
- Delegate schema generation, review, snapshots and migrations to Borm using one configuration and history. Keep custom PostgreSQL functions and triggers in reviewed SQL migrations. Prove empty install, upgrade from the previous release, repeated application, drift rejection and interrupted migration recovery. Runtime roles cannot migrate.
- Generate OpenAPI and policy inventory. Test missing identity, malformed input, denial before database access, success, conflict, replay and no-store responses. Compare generated projects with the same tests as hand-written ones.

## 3. Critical financial execution

**Implemented reference path.** POST /transfers/{id}/post accepts an empty body and one Idempotency-Key. The guard supplies the authenticated issuer, subject and authorized tenant. PostgreSQL resolves the local actor under lock. An existing immutable instruction supplies the amount and beneficiary. Replay identity is tenant, actor and request key, bound to the instruction. Separate uniqueness on the instruction prevents duplicate postings with new keys. For future commands with mutable payloads, bind the key to operation, resource, expected revision and canonical validated values.

- Lock the instruction, verify maker and approval, then resolve receipts. Lock both accounts in consistent identifier order. Check currency and funds under lock. Claim the receipt, update balances and revisions, write matching signed legs, mark posted and insert audit and outbox records in one transaction. A deferred constraint checks both legs against the instruction. Return success only after commit.
- The sample uses positive signed 64-bit minor units, explicit scale up to nine, checked parsing and no implicit rounding. Add an effective-dated currency registry, named rounding rules and bounded decimal rate types before introducing FX, fees or interest. Require per-currency balancing and explicit clearing accounts.
- SQL functions support reservation, partial capture, expiry checks, release and linked reversals with cumulative caps. Add separately authorized service routes and test simultaneous capture, reversal and close-of-day boundaries.
- Immutable openings and journal entries feed the balance drift view. Add independent rebuilding from archived events and business-reference uniqueness per payment rail.

## 4. Identity, approvals and database roles

- Resolve tenant membership from a verified principal. Recheck active authority, resource access, current limits and approval validity inside the transaction before returning any saved result. Record policy version and effective authority. The HTTP test holds an uncommitted binding revocation, verifies a replay waits on the row lock, then commits and requires a denial.
- Migration 34 records policy version, maker principal and independent checker votes against immutable instructions. It applies the threshold to postings, captures and reversals. Qualify policy administration, checker authentication and the replacement workflow with the institution.
- roles.sql provisions five NOLOGIN roles. Migration 33 gives hp_api access to principal-based posting and status. The loopback test verifies tenant isolation and revocation with one pooled connection. Setup and the in-process recovery fixture use the database owner. Qualify the institution’s verifier and identity provisioning lifecycle before release.
- Archive audit evidence outside the write domain. Include successful commands, denied attempts, reconciliation transitions and privileged administration. Keep failed-attempt evidence separate from transactions that can roll back. Define retention, deletion exceptions and redaction with the institution.

## 5. Recovery, retries and workers

| Observation | Action | Required test |
|---|---|---|
| Confirmed commit | Return posted, or replay from the matching receipt | Drop HTTP response and repeat on another process |
| Same key, different instruction | Conflict with no second mutation | Verified with a blocked second instruction and a post-lock shortfall |
| Ambiguous connection failure | Read authoritative receipt in a new transaction. Missing evidence stays unresolved | Verified before COMMIT and after server confirmation on loopback |
| Proven serialization abort or deadlock | Retry entire transaction within deadline only after exact phase and SQLSTATE support | Force both failures and exhaust retry budget |
| Worker lost after delivery | Reclaim after expiry, use stable destination reference and reconcile | Verified worker exit after a synthetic consumer commit. Repeat with the selected provider |
| Authority withdrawn | Deny without disclosing a receipt | Revoke membership then retry |

The current sql.Error surface cannot establish PostgreSQL SQLSTATE and transaction phase. Do not retry an ambiguous write automatically. Extend the driver contract to report known abort, committed or indeterminate, and discard unusable leases. GET /transfers/{id}/status checks authority and the request key. Persist an operation reference for unresolved work beyond the caller’s request lifetime. Use a bounded reconciliation queue and manual review for unresolved external outcomes.

Claim due outbox rows with SKIP LOCKED, commit the lease before sending, finish only with an active unique lease token. The SQL implementation tracks generations, prevents token reuse and supports backoff, quarantine and redrive. Qualify retry budgets and redrive permissions with the delivery provider. Keep provider calls outside write transactions. Guarantee at-least-once delivery with consumer deduplication. Test slow consumers, stale acknowledgements, duplicate callbacks and downtime across restarts.

## 6. Qualification and rollout

1. The local suite tests immediate shutdown with an in-flight debit, named point-in-time recovery from archived WAL, logical restore and planned standby promotion. The [recovery drill](verify_recovery.sh) compares application tables before and after each recovery boundary. Still qualify remote archive retrieval, unplanned site failover and external reconciliation against the institution’s recovery objectives. Zero unexplained differences, duplicate debits or lost acknowledged postings is the acceptance criterion within the declared durability envelope.
2. The [local benchmark](bench/README.md) measures the Borm repository and in-process HTTP with independent accounts, a hot account, duplicate requests and pending deliveries. It records posting rate, latency percentiles, long lock waits and oldest pending event. The separate --pool drill verifies saturation and recovery with one shared connection. Add scheduled arrivals, driver retry counters and unknown outcomes under sustained load. Establish budgets on representative infrastructure before enabling traffic.
3. Verify trusted transport, key handling, identity, backup access, incident response and jurisdiction-specific obligations independently. Blood's experimental crypto and TLS remain a release blocker for real funds. Record recovery point and time objectives and rehearse operator actions.
4. Roll out first to disposable synthetic environments, then a separately approved isolated pilot. Compare a read-only reconciliation projection before enabling mutations. On drift, pause writes and worker claims, preserve receipts and journal history, drain active operations and resolve unknowns. Roll back binaries only with compatible schema. Use forward repair migrations and linked compensating entries for posted money.
5. For SkyConnect, first qualify its toolchain upgrade separately. Port one settlement workflow behind a feature flag and reuse its business uniqueness and guest migration tests. Never dual-write payments. Require matching reports and recovery evidence before expanding.
