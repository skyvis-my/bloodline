# Loopback banking API

This disposable example runs a Bloodline HTTP listener and a private PostgreSQL cluster.
It uses the [ledger](../../extensions/ledger/) and [approval controls](../../extensions/controls/)
without adding dependencies to the default server. Use Blood 0.0.29, PostgreSQL with
`initdb`, `pg_ctl` and `psql`, OpenSSL and curl. Run as a non-root user from the repository root.

```sh
sh examples/banking/run.sh verify
sh examples/banking/run.sh serve
```

The first command runs unit, PostgreSQL and HTTP checks. The second starts a fresh fixture.
The defaults are `BANK_PORT=19631` and `BANK_DB_PORT=19632`. Use `PG_BIN` to select a PostgreSQL bin directory.
Copy the printed export line into a second local terminal. Keep the credentials private.
Stopping the server removes the database and invalidates all three random tokens.

## Try a transfer

Alice starts with 100000 MYR minor units. Bob starts at zero. The maker proposes
a payment of 500 minor units, the checker approves it and the maker posts it.

```sh
bank=http://127.0.0.1:19631/bank
curl -i -H "Authorization: Bearer $BANK_MAKER" "$bank/balance/alice"
curl -i -X POST -H "Authorization: Bearer $BANK_MAKER" -H 'Idempotency-Key: proposal' "$bank/propose/alice/bob/MYR/500"
curl -i -X POST -H "Authorization: Bearer $BANK_CHECKER" -H 'Idempotency-Key: review' "$bank/approve/proposal"
curl -i -X POST -H "Authorization: Bearer $BANK_MAKER" -H 'Idempotency-Key: debit' "$bank/transfer/proposal"
curl -i -H "Authorization: Bearer $BANK_MAKER" "$bank/balance/alice"
curl -i -H "Authorization: Bearer $BANK_AUDITOR" "$bank/reconcile"
```

Alice now has 99500 posted and available. Repeat the debit with the same key to
get the original success without posting twice. A changed intent under a successful
key returns 409. Only successful writes reserve a key. A 503 `outcome_unknown`
after submission means the server could not confirm the outcome. Retry with the
same actor, key and payload, including after a lost HTTP response. The server
checks the current role before returning a receipt. A new key could move money
again. The application role has a 500 ms lock timeout and a 2 s statement timeout.
Each key starts with a lowercase ASCII letter
followed by up to 47 lowercase ASCII letters, digits or hyphens.

All paths below start at `/bank`. Send no body or query string. Every POST needs a key.

| Method and path | Actor | Effect |
| --- | --- | --- |
| GET /balance/{account} | maker | Read posted and available minor units for alice or bob |
| POST /propose/alice/bob/MYR/{amount} | maker | Request an approval |
| POST /approve/{proposal-key} | checker | Approve that request |
| POST /transfer/{proposal-key} | maker | Consume approval and post |
| POST /reverse/{transfer-key} | checker | Post an offsetting entry once |
| POST /hold/alice/bob/MYR/{amount} | maker | Reserve available funds |
| POST /release/{hold-key} | maker | Cancel an active reservation |
| POST /settle/{hold-key} | checker | Approve and post a reservation |
| GET /reconcile | auditor | Return 200 when posted balances match the journal and 409 on a mismatch |

The public `GET /health` checks listener readiness. Protected responses use
`Cache-Control: no-store`. Invalid input returns 422, access denials 403,
missing references 404, conflicts or insufficient funds 409 and database
failures 503. See [the HTTP checks](checks/wire.sh) for request sequences.

## Scope and failure handling

The token verifier produces an opaque principal. The database adapter checks
the operation against that principal and binds the full command to a linear
permit. Executing the permit consumes it. The adapter sends the authenticated
actor and the bound command to a single PostgreSQL function. New proposals
and holds use [balanced journal pairs](../../extensions/ledger/journal.blood).
The SQL function rechecks the caller before replay and verifies both principals
when consuming an approval. Revoking the checker blocks an approved transfer
until access returns or the approval expires. The restricted database login must remain private because
that function trusts the application's actor assertion. The migration owner
has no login. The fixed demo tenant permits only Alice-to-Bob payments, with
immutable beneficiary version 1, a 100000 per-payment cap and a 200000 daily cap.
Approvals expire after five minutes. The maker must release an expired hold.
A reversal does not reset daily spending.

A transaction-scoped lock serializes this tenant's writes. The PostgreSQL
statement commits the approval, posting or hold change and receipt together.
The [rollback checks](checks/rollback.sql) inject a failure at receipt insertion
and test a limit change before settlement. The [separate recovery drill](qualification/README.md)
exercises the ledger under concurrency and physical recovery.

This example uses loopback plaintext HTTP, local test credentials, one database
connection per operation and a fixed account pair. Its tests cover those conditions.
It provides no production identity provider, external payment rail or regulatory certification.

The [wire checks](checks/wire.sh) also interrupt a client during settlement.
They require the receipt to exist before the retry, then check both balances
and the journal count. This covers a missing HTTP response after a successful
write separately from the statement timeout that rolls back a write.
Run [all six local financial gates](../../extensions/ledger/README.md#local-qualification)
with `sh tests/financial.sh`.
