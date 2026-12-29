# Core persistence and Critical implementation plan

[Enforcement criteria C7–C14](CRITICAL_NEXT.md) · [Ten-framework comparison](CRITICAL_RESEARCH.md)

[Baseline implementation C1–C6](CRITICAL_IMPLEMENTATION.md)

## Boundaries

Minimal stays HTTP-only. The Borm option demonstrates a typed tenant-scoped read. The Borm starter with caching adds startup checks, shared pool configuration, parallel workers and optional caching. Critical supplies an authenticated command pipeline using the same Borm runtime. The financial reference has its [own plan](../finance/PLAN.md) and database.

## Delivery and verification

| Stage | Implementation | Acceptance check |
|---|---|---|
| Select the profile | [Generator](../new.sh) copies only the selected templates and pinned Borm packages | The [Critical example](../../../examples/critical/README.md) has seven forward migrations, no role script and no financial routines. |
| Authorize and bound inputs | [Command adapter](../../critical/service/commands/command.in) and [route registration](../../critical/service/commands/archive.in) | Deny unconfigured or unauthorized callers. Refuse undeclared bodies, multiple keys, weak versions and overflow. Use the verified tenant and subject on both routes. |
| Isolate execution | [Borm runtime](../runtime/queries.blood) and [transaction coordinator](../../critical/service/commands/atomic.in) | Only the Critical coordinator passes a transaction scope to the internal change. An unscoped mutation fails. Only the runtime imports the driver. |
| Prevent duplicates | [Record builders](../../critical/service/commands/records.in) and [constraints](../../../examples/critical/sql/01_commands.sql) | Reserve the tenant, subject, operation and key before mutation. Compare resource, version and semantic descriptor on duplicates. Never run the mutation on a conflicting reservation. |
| Detect stale updates | [Example mutation](../../critical/service/commands/archive.in) uses Borm bump_version | Require a scoped predicate and one affected row. Roll back a miss or unexpected row count. |
| Persist evidence | [Transaction tests](../../critical/service/commands/atomic_tests.in) | Receipt, change, audit and outbox share one commit. A failed audit or outbox insert rolls everything back. Persist only the defined command fields. |
| Resolve uncertainty | Fresh receipt read after ambiguous failures | Report replay only when a matching receipt is visible. Missing evidence stays unknown. Do not retry the mutation automatically. |
| Verify the public surface | [HTTP tests](../../critical/service/tests/http_tests.in) and [CLI checks](../../critical/contract_check/verify_contract.blood) | Compare generated operations, body limits, headers, response codes and access metadata. Only health is public. |

Run `sh extensions/borm/verify.sh --borm` for these framework checks. The recorder tests check calls and error handling. They cannot establish server durability or concurrency behavior.

## Before deployment

1. Supply an identity provider and resource policy. Exercise denial, revocation and tenant separation with application identities. Decide which identifiers may be retained in evidence and restrict access to them.
2. Provision separate migration and runtime credentials. Use a fresh schema for this example. Existing financial installations require an application migration plan and must keep their own migration history.
3. Configure end-to-end deadlines and choose pool and worker budgets under representative load. Check real contention, duplicate submissions, disconnects and recovery on the chosen deployment backend.
4. Connect a destination to the opt-in dispatcher. Set retry limits, consumer deduplication and evidence retention. Test a crash between publication and acknowledgement.
5. Extend the receipt comparison before extending the state payload. Include every input affecting semantics and test conflicting changes against the same key.
