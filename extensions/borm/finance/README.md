# Optional financial reference application

This directory preserves the original transfer workflow and its historical verification results. These routines, migrations and role definitions are excluded from generated starters. Use a separate database. Run commands from the Bloodline checkout.

## Optional database integration checks

Run as an unprivileged user with Blood 0.0.29, OpenSSL, curl and PostgreSQL server and client tools. Set PG_BIN to select a version. Each invocation creates and removes disposable loopback databases.

```sh
export PG_BIN=/opt/homebrew/opt/postgresql@18/bin
sh extensions/borm/verify.sh --sql
sh extensions/borm/verify.sh --migrations
sh extensions/borm/verify.sh --recovery
sh extensions/borm/verify.sh --pool
sh extensions/borm/verify.sh --starters
sh extensions/borm/verify.sh --finance
```

- `--sql` exercises the raw schema and isolated SQL cases.
- `--migrations` checks Borm upgrades, repeat runs, clean installs and SQL cases.
- `--recovery` checks crash restart and named point-in-time restore.
- `--pool` exercises one shared connection under HTTP contention.
- `--starters` generates, builds, migrates and serves all three options.
- `--finance` runs the full reference workflow, including recovery.

The empty test databases allow Borm's destructive-statement override because protective BEFORE TRUNCATE triggers trip its check. Review migration plans separately for any existing database. The harness forces deferred checks before rolling back each SQL fixture.

The [posting benchmark](bench/README.md) compares the scoped Borm repository and in-process HTTP path with equal durability settings. Run `sh extensions/borm/verify.sh --bench > posting.jsonl` and validate with `blood run extensions/borm/finance/bench/run.blood -- report < posting.jsonl`.

## Recovery drill

Run `sh extensions/borm/verify.sh --recovery` with matching PostgreSQL server and client binaries including pg_basebackup and pg_verifybackup. The full suite runs the same [drill](verify_recovery.sh). It creates its own archive, checks the connected data directory against the temporary cluster and uses only synthetic ledger entries. A normal run deletes the test cluster, archive and recovery branch on exit.

1. Approve three transfers using two checkers. Take and verify a physical backup before any posting.
2. Commit the first debit, record a named restore point and commit the second debit. Switch WAL segments and wait for the archive copy to finish.
3. Hold the third debit open after the posting function returns. Stop the disposable primary in immediate mode, restart it and check that the first two commits survive while the unfinished transaction leaves no evidence.
4. Start a second cluster from the verified backup with the archive as its WAL source. Stop recovery at the named point. Require one receipt, two journal legs, one posted audit event, one scheduled delivery and balances of 600 and 400 minor units. A repeat of the first request must replay.
5. Compare every hp table on the restored branch to the saved state at the target. Check that the primary still has both committed transfers and balances of 400 and 600 minor units.

The second debit is intentionally absent on the restored branch. A missing receipt there reports unresolved. It cannot establish that the original payment failed. In an incident, keep posting and delivery paused until later acknowledgements, provider effects and ledger evidence are reconciled. The drill uses one machine and local storage. It cannot qualify remote backup retention, disaster recovery time, storage failure or site failover.

## Local qualification on 28 December 2026

Before the runtime split, the PostgreSQL 18.7 reference run used Blood 0.0.25 and Borm a1c8d3c. It passed 15 Blood tests and 61 isolated SQL cases. Borm applied 34 migrations on a clean database and zero on repeat. The immediate shutdown and named restore point drills passed with all 34 migrations on PostgreSQL 17.12, 18.7 and 19.0.

[Migration 34](sql/34_quorum.sql) adds versioned approval policies, independent votes and recorded decisions. The [concurrent voting drill](checks/verify_quorum.blood) passed on PostgreSQL 17, 18 and 19. Two simultaneous final votes produced one approval and one denial. A vote waiting on policy installation used the new threshold. A vote past its deadline no longer contributed to quorum. See the [policy guide](identity.md#critical-approval-policy).

[Migration 33](sql/33_identity.sql) maps an authenticated issuer and subject to the institution’s tenant-specific actor. The financial example requires the hp_api login role and verifies grants on startup. See the [provisioning and upgrade instructions](identity.md#critical-identity-integration). The generated project has no built-in identity provider.

The minimal starter passed 616 tests without SQL dependencies. On PostgreSQL 18, the plain Borm, Borm with caching and Critical starters all built, migrated twice and served health requests under a restricted login. Each returned HTTP 403 for an unauthenticated protected request.

The [pool drill](checks/verify_pool.blood) substitutes a synthetic identity only in the disposable finance server. Six HTTP workers share one connection. A separate session holds an instruction lock while four other HTTP requests compete for the pool. The harness checks the live PostgreSQL session count, four HTTP 503 responses, continued health access and successful posting or replay after release. Zero and 40 ms checkout waits passed on PostgreSQL 17, 18 and 19. The same HTTP fixture also tests independent postings for two tenants sharing an instruction ID and request key, an unknown issuer, removal of a posting grant and revocation of a binding. This tests saturation with an available HTTP worker. If every worker blocks on SQL, health may also stall.

The in-process HTTP client posted MYR 4.00 against MYR 10.00, replayed the request and checked status. Independent database reads verified the receipt and outbox acknowledgement. Sixteen concurrent SQL submissions then competed for the remaining MYR 6.00. One posted, seven replayed and eight returned insufficient funds. Balances after contention were 200 and 800 minor units.

The upgrade drill on PostgreSQL 18 installed migrations 1–31, posted a transfer, applied migrations 32–34 and replayed the saved receipt without a second debit. A competing instruction blocked on the same account and key now reports conflict even when the winning debit leaves too little to fund it.

[Connection-loss tests](checks/verify_commit.blood) cut the local PostgreSQL connection before forwarding COMMIT and after receiving CommandComplete. The first case returned HTTP 503 with outcome_unknown and left no posting evidence. The second recovered HTTP 200 with replayed and one durable posting. Each issued one posting query, one recovery lookup and one explicit status request. These tests use the real release executable with a synthetic in-process identity.

The [worker drill](verify_delivery.sh) stops the first worker after a separate PostgreSQL consumer accepts the event. On lease expiry a replacement sends the same tenant and instruction reference. The consumer deduplicates it, the old lease cannot finish and the new lease succeeds. This proves one effect for this test consumer only.

The recovery drill compares balances, journal, audit, receipts, outbox, policies, votes and final approval decisions after logical restore. A caught-up standby was promoted after primary shutdown and replayed a committed request without another debit. These drills cover planned recovery. Real payment-provider behavior, production failover, authenticated multi-tenant traffic, external delivery and throughput qualification remain open. No production deployment or banking certification is implied.

