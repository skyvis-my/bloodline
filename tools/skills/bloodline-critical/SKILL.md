---
name: bloodline-critical
description: Implement or review Bloodline Critical versioned PostgreSQL commands, durable idempotency receipts, ambiguous commits, audit records and transactional outbox delivery.
---

# Bloodline Critical

Use Critical for a versioned write whose caller may lose the response after commit. The experimental archive example uses synthetic data. Keep qualification evidence specific to the tested command and database.

## Generate and verify

Use Blood 0.0.28. The example fetches the pinned Borm packages through its lockfile. Run the following from the Bloodline checkout.

```sh
sh examples/critical/setup.sh commands archive
cd commands
blood pkg fetch
blood test hp
blood test critical
blood build hp.main --release -o server
../bloodline-cli policy check
```

The recorder exercises transaction ordering. For database evidence follow the [example runbook](https://skyvis-my.github.io/bloodline/critical-example.html), apply the matching migrations with the owner role and run the server with restricted application grants.

## Authorize each attempt

In hp/main.blood implement `identify` from verified claims and `permit` for the exact principal, action and resource. Check Submit and Status separately on every attempt, including replay. Test revocation after success. Preserve stable identities across deployments.

## Reuse Borm and Critical

Check the application's pinned signatures first. For an existing service, keep its transaction owner. In versions that expose it after 0.4.1, `critical.run` manages the lease, transaction and retries. Enter the authorized scope inside each attempt before reading replay data or applying a change. Use the supplied connection throughout. A retry can repeat the callback, so enqueue external work in the transaction and deliver it separately.

| Operation | Existing helper |
|---|---|
| Tenant-scoped query or mutation | Build with `bf_select` or `bf_mutations` and bind with `critical.tenant_read`, `tenant_update` or `tenant_delete`. Check the expected row count. |
| Stored function with plain parameters | `critical.tenant_call(tenant, "shop", "enter_scope", params)` reserves the first slot for the verified tenant. Supply only the remaining parameters. |
| Function needing SQL casts or expressions | Use `critical.tenant_plan` with a `bf_pg_tx.Plan` and fixed `.Call` arguments. Keep schema, function and SQL expressions in trusted code. Pass request values as bound parameters. |
| Result cell containing an unsigned decimal | Use `bf_pg_tx.cell` then `bf_pg_tx.whole` if leading zeros are valid. Apply the domain ceiling separately. |

Keep the SQL and parameters from the same bound statement. Test two tenants sharing a resource ID and verify denial leaves the database unchanged. When simplifying a write, preserve the original receipt comparison fields and conflict precedence. The database payload can differ from the evidence used for replay.

## Exercise a lost response

Send a bodyless POST to `/projects/p1/archive` with a fresh opaque Idempotency-Key and strong `If-Match: "1"` for a version-one fixture. Race identical submissions. Verify one version increment, one matching receipt, one audit entry and one outbox event in the same transaction. Expect a conflict for the same key with a different expected version. Use a fresh key to test a stale precondition.

On `503 outcome_unknown`, read `GET /projects/p1/status` with the original identity, key and version. A missing receipt leaves the outcome unresolved. Preserve the key and reconcile before initiating another change.

## Verify recovery

Inject a failed write in a disposable database and confirm rollback. Exercise a worker restart between publication and acknowledgement. Deduplicate by event ID and inspect quarantine. Keep delivery outside the request path. Review the [implementation](https://skyvis-my.github.io/bloodline/implementation.html) before extending the registry, transaction mapping and comparison fields. Report recorder, live database and delivery results separately.
