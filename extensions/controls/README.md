# Optional transfer controls

[controls.sql](controls.sql) is a PostgreSQL component for applications that
need one independent checker before a transfer. It installs no routes, users
or starter dependencies. Apply it with the trusted migration owner in a single
transaction on a database where that owner controls the schema.

```sh
psql -X -v ON_ERROR_STOP=1 -1 -f extensions/controls/controls.sql
```

The application must authenticate the actors, resolve aliases to one permanent
principal ID per person, and authorize access to the tenant, source account
and beneficiary. Never let a caller supply their own role or principal. The
database checks role membership against these canonical IDs. Protect the
mapping and never reassign an ID. Grant schema usage and execution only to the
trusted command owner that performs those checks. Keep clients away from the
tables and raw functions. In particular, someone allowed to call both functions
directly could submit two different identities.

```sql
INSERT INTO controls.roles (tenant,actor,can_make,can_check)
VALUES ('demo','maker',true,false), ('demo','checker',false,true);
INSERT INTO controls.limits (tenant,source,currency,per_transfer,daily)
VALUES ('demo','alice','MYR',100000,200000);
GRANT USAGE ON SCHEMA controls TO command_owner;
GRANT EXECUTE ON FUNCTION controls.propose, controls.approve, controls.consume TO command_owner;
```

1. Call `controls.propose('demo','maker','tx1','alice','bob',1,2500,'MYR')`.
   The unique tenant/request pair identifies an immutable intent. Use positive
   integer minor units, a configured uppercase currency and a positive beneficiary
   version that changes whenever the destination details change. Identifiers
   are limited to 128 bytes. A request expires five minutes after creation.
2. Show the checker the stored intent through an authorized application view.
   Call `controls.approve('demo','checker','tx1')` under the checker's identity.
   A checker who also made the request cannot approve it. Approval preserves
   the original deadline.
3. Inside the posting transaction lock the current beneficiary, load the current
   version and call `controls.consume` with the same arguments as proposal, using
   that live version. Require an explicit true result. If either role is missing,
   the intent differs, the approval expired or the limit is exceeded, stop.
   A success spends the approval and charges the source's UTC daily allowance
   in that currency. Roll back on any posting failure. Use the application's
   durable command receipt for authorized retries and uncertain commits.

The audit records successful proposal, approval and consumption with actor and
time in the same transaction. A rollback removes its effects. The command owner
should record denied attempts separately without exposing private payment data.
There is no emergency bypass. Revoke access through the role table. Restored
access re-enables an unexpired approval. Keep requests and audit records together
under the application's retention policy and never recycle request IDs.

Run `sh extensions/controls/verify.sh` as a non-root user with PostgreSQL tools
on PATH or under PG_BIN. It uses a disposable Unix-socket cluster, reapplies the
migration and checks grants, intent binding, revocation, limits, expiry, rollback
and concurrent consumption. The [banking example](../../examples/banking/)
owns its posting transaction.
