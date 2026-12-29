# Local ledger recovery drill

Run from the repository root as an unprivileged user with PostgreSQL server
and client tools installed together. Tested with PostgreSQL 19. Set
`PG_BIN` to override the directory from `pg_config --bindir`.

```sh
sh examples/banking/qualification/verify.sh
```

The runner creates private Unix sockets and disposable clusters under
`/tmp`. TCP is disabled. Local trust is confined to that private directory.
Successful runs remove their data. On failure the runner attempts to stop
all its servers and prints the directory for inspection. Check the exit
status as well as the JSON record on stdout.

| Stage | Required observation |
| --- | --- |
| Concurrent posting | Eight clients each submit the same intent followed by 16 independent postings in opposing directions. All 136 responses map to 129 journal entries. |
| Crash restart | Interrupt PostgreSQL during a separate uncommitted posting. All 130 committed rows survive and the unfinished posting disappears. |
| Promotion | A synchronous physical standby applies the next posting before acknowledgement. Stop the primary immediately, verify its stopped status and absent socket, then move its data directory before promotion. All 131 rows survive. An exact retry returns the original ID and a changed amount fails. A new posting succeeds. |
| Restore | Verify a fresh physical backup with `pg_verifybackup`, shut down the promoted instance and start a separate copy. All 132 rows survive and another write brings the count to 133. |

The client keeps acknowledged command and journal IDs outside PostgreSQL.
At each recovery boundary the runner compares the full ordered journal with
its pre-fault copy and independently recomputes balances across all accounts.
Any difference fails the run. Timings use PostgreSQL wall-clock milliseconds
and include client and verification overhead. Restore timing includes shutdown
and copying the backup, excluding backup creation and manifest verification.

This exercises [ledger SQL](../../../extensions/ledger/ledger.sql) on one
machine. Fencing assumes exclusive control of these local processes. The
drill leaves host loss, partition fencing, writes after the backup cutoff,
HTTP recovery and production recovery targets unverified.
