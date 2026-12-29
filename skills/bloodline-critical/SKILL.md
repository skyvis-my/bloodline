---
name: bloodline-critical
description: Implement or review Bloodline Critical versioned PostgreSQL commands, durable idempotency receipts, ambiguous commits, audit records and transactional outbox delivery.
---

# Bloodline Critical

Use Critical for a versioned write whose caller may lose the response after commit. The experimental archive example uses synthetic data. Keep qualification evidence specific to the tested command and database.

## Generate and verify

Use Blood 0.0.25 and set BORM_ROOT to the Bloodflow checkout containing the revision in high_pressure/borm.rev. From the Bloodline checkout run the following for a fresh application.

```sh
./bloodline-cli new commands --profile high-pressure --critical --with-archive --db postgres
cd commands
blood pkg fetch
blood test hp
blood test critical
blood build hp.main --release -o server
../bloodline-cli policy check
```

The recorder exercises transaction ordering. For database evidence follow the [starter runbook](https://skyvis-my.github.io/bloodline/starter.html), apply the matching migrations with the owner role and run the server with restricted application grants.

## Authorize each attempt

In hp/main.blood implement `identify` from verified claims and `permit` for the exact principal, action and resource. Check Submit and Status separately on every attempt, including replay. Test revocation after success. Preserve stable identities across deployments.

## Exercise a lost response

Send a bodyless POST to `/projects/p1/archive` with a fresh opaque Idempotency-Key and strong `If-Match: "1"` for a version-one fixture. Race identical submissions. Verify one version increment, one matching receipt, one audit entry and one outbox event in the same transaction. Expect a conflict for the same key with a different expected version. Use a fresh key to test a stale precondition.

On `503 outcome_unknown`, read `GET /projects/p1/status` with the original identity, key and version. A missing receipt leaves the outcome unresolved. Preserve the key and reconcile before initiating another change.

## Verify recovery

Inject a failed write in a disposable database and confirm rollback. Exercise a worker restart between publication and acknowledgement. Deduplicate by event ID and inspect quarantine. Keep delivery outside the request path. Review the [implementation](https://skyvis-my.github.io/bloodline/implementation.html) before extending the registry, transaction mapping and comparison fields. Report recorder, live database and delivery results separately.
