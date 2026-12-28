# Review and release a service

Use this checklist for an application built from a Bloodline starter. The framework is experimental. Choose acceptance thresholds for the workload and record which dependencies were actually exercised.

## Identify the candidate

Record the application revision, Blood version, dependency lockfile and the Bloodline revision used to generate the snapshot. For database starters record `borm.rev` and applied migration versions. Updating the framework checkout leaves previous snapshots unchanged.

To review an upgrade, generate the same template into a separate directory at the proposed revision. Compare the library, workspace manifest, lockfile, templates and generated tests. Port application-specific changes deliberately. Preserve verifier wiring, identity mappings, receipt scope and custom policies.

## Check the public contract

1. Export the current OpenAPI baseline from the previous application. Run the candidate’s [contract checks](contracts.md) against that baseline.
2. Review method, path, body cap, verifier, resource policy and response headers. Confirm every public route has an owner and an explicit reason.
3. Exercise denial, one authorized request, malformed input and a wrong-resource request. Confirm logs omit credentials and private fields.
4. Build the entry point in release mode. Run that binary with the deployment configuration in an isolated environment.

## Qualify dependencies

| Workload | Exercise | Record |
|---|---|---|
| HTTP only | Restart under traffic and drain connections | Readiness, incomplete requests, latency |
| PostgreSQL | Exhaust the pool and release connections | Checkout wait, rejection and recovery |
| Redis | Read across workers after committed invalidation | Time to convergence and tenant separation |
| Critical | Retry a lost response and restart delivery | Version, receipt count, outbox state and duplicate handling |

Use [operations](https://skyvis-my.github.io/bloodline/operations.html) for the catalog application and [Kubernetes](https://skyvis-my.github.io/bloodline/kubernetes.html) for its manifests. Adapt image, command, port and probes to the generated service. A public health response alone cannot prove a protected write or dispatcher works.

## Roll out and roll back

Retain the previous immutable artifact and configuration. Confirm that old and new binaries can use the migration state before mixing versions. Start with limited traffic. Compare error rates, tail latency, pool pressure and event backlog with the previous revision under similar load.

If a gate fails, stop increasing traffic. Route back to the previous compatible deployment and verify the same health, denial and authorized cases. If the old version cannot read the new schema or receipt format, pause affected writes and reconcile pending commands before recovery. Preserve receipts through the retry window. A binary rollback does not undo committed business changes.
