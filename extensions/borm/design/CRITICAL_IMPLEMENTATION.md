# Implementing Critical enforcement

[Enforcement criteria C7–C14](CRITICAL_NEXT.md) · [Ten-framework comparison](CRITICAL_RESEARCH.md)

The [ten-framework review](CRITICAL_RESEARCH.md) motivated the tasks below. Use the [example guide](../../../examples/critical/README.md#critical-commands) for the current API. The task descriptions below retain the broader design goals.

## PostgreSQL commands in Admin

The [shared adapter](../../critical/runtime/postgres.blood) coordinates ordinary reads, writes and read-only receipt probes. See [Admin dispatch](../../../examples/commerce/admin/server.blood) for the transaction boundary and [request preparation](../../../examples/commerce/admin/receipts.blood) for application policy. Authenticate and authorize before calling `begin`. Install rollback on errors, dispatch only on `Applied`, and roll back any other decision before returning it. Call `finish` once after a successful handler. A failed commit acknowledgment leaves the outcome unknown. Reconcile with the original key before retrying.

The adapter requires the commands and journal tables in [migration 28](../../../examples/commerce/native/migration/fixture/migrations/20-29/28_critical.sql) and the fingerprint and journal trigger in [migration 50](../../../examples/commerce/native/migration/fixture/migrations/50-59/50_command_evidence.sql). For Admin, apply all migrations in filename order. The adapter reads live and archived receipts through `critical.command_history` in [receipt retention](../../../examples/commerce/native/migration/fixture/migrations/99/99_retention.sql) and uses [reconciliation](../../critical/runtime/commands/reconcile.blood) for version and payload comparison. The legacy receipt import in migration 28 is Admin-specific. A handler must use the same connection for all writes. External effects require a separate delivery mechanism. The two-second lock timeout bounds individual lock waits, not total request duration.

The external Borm PostgreSQL transaction adapter owns the leased connection’s transaction boundaries. Critical coordinates receipt reservation, retry policy and reconciliation. The adapter imports `bf_select` and `bf_mutations` from the checkout configured by the [Admin runner](../../../examples/commerce/run.sh). It accepts text, signed integer and boolean binds. Unsupported values fail before SQL execution. Both `update` and `versioned` reject explicit whole-table writes. The caller supplies tenant and resource predicates. For `versioned`, Borm adds the expected version filter and increment. Zero affected rows returns `Stale`. More than one row triggers rollback and returns `Internal`. See [checkout](../../../examples/commerce/admin/cart/workflow.blood) and [after-sales requests](../../../examples/commerce/admin/operations/aftersales.blood).

Admin shares a two-connection pool between its two workers. A lease covers the full command including rollback, so no handler opens a nested connection. Probes run in read-only transactions. Admin starts a five-second budget before acquiring a lease. The remaining time caps both the two-second lock wait and the statement timeout. PostgreSQL 17 and later also enforce a transaction timeout. Only server-confirmed deadlocks and serialization failures with successful rollback qualify for [bounded retry](../../critical/runtime/commands/retry.blood). The application still owns authorization and the lifetime of the pool.

## Implementation status

| Area | Shipped in the generator | Remaining scope |
|---|---|---|
| C1 | [Closed registry](../../critical/service/policy/registry.in), final mount check and [independent contract gate](../../critical/contract_check/verify_contract.blood) | State ships by default. Archive requires the `archive` profile. Restore is a fixture. |
| C2 | [Identity and policy hooks](../../../examples/critical/main.in) and private resource grants | Application identity verification and issuer mapping. |
| C3 | [Private coordinator](../../critical/service/commands/atomic.in) and [tenant-scoped update](../../critical/service/commands/archive.in) | New mutation types and state-dependent ACL policies require reviewed mappings. |
| C4 | [Bodyless input and closed results](../../critical/service/commands/command.in) and no-store tests | Only the state write accepts a payload. Applications supply the observer sink. |
| C5 | [Shared admission](../../critical/service/admission.in), separate quota lanes and cooperative budget | External deadline enforcement and fleet-wide limits. |
| C6 | [Borm delivery](../../critical/service/delivery/delivery.in), generation fencing and quarantine | Destination implementation, worker scheduling, retention and operational qualification. |
| C7 | [Matched actions](../../critical/service/policy/registry.in) bind exact grants, receipt namespaces and status lanes | Review each new resource mapping and operation pair. |
| C8 | [Credential checks and issuer scoping](../../critical/service/commands/command.in) before command preparation | Applications verify identities and evaluate claims. State also requires live grants. |
| C9 | [Transaction phase checks](../../critical/service/commands/atomic.in) and one fresh read after an uncertain commit | Qualify connection failures against the deployment. |
| C10 | [Closed decisions and observer](../../critical/service/commands/outcome.in), [wire schemas](../../../examples/critical/profile_contract.in) and [negative checks](../../critical/contract_check/test_contract.blood) | Keep the expected contract independent. |
| C11 | [Tenant and principal quotas](../../critical/service/admission.in), separate probes and reserved status capacity | Local by default, with optional shared Borm quotas. |
| C12 | Bodyless archive and versioned state payload | Review new input formats separately. |
| C13 | [Lease-aware publication](../../critical/service/delivery/delivery.in) with a bounded timeout | Publisher must enforce the timeout and consumers must deduplicate. |
| C14 | [Version probe](../../critical/service/commands/compatibility.in) before serving | Migration owner applies all generated migrations. Verify runtime grants separately. |

## C15–C22 implementation

The generated [application](../../../examples/critical/main.in) uses `critical.project_commands(verify, [critical.ProjectCommand.SetState])` by default. Use the `archive` profile to include the original bodyless archive pair. Update the independent expected route inventory when intentionally changing the generated default.

| Primitive | Enforcement | Regression check |
|---|---|---|
| C15 Command declarations | [Pair registry](../../critical/service/policy/registry.in) derives submit and status bindings from one declaration. | Empty and duplicate selections fail registration. |
| C16 Scoped persistence | [ScopedProject](../../critical/service/commands/archive.in) binds tenant, project, prior state and version to a Borm update. | Both boolean targets and their opposite-state predicates are checked. |
| C17 Live policy | [Grant guard](../../critical/service/policy/enforcement.in) takes a shared Borm lock inside the transaction. | Missing permission stops the reservation. Recovery checks permission before disclosure. |
| C18 Typed input | [Adapter](../../critical/service/commands/command.in) accepts one JSON boolean member and applies the per-route byte limit. | Unknown, duplicate, malformed and oversized input stops before persistence. |
| C19 Semantic replay | [Records](../../critical/service/commands/records.in) store a versioned descriptor with the receipt and outbox. Audit defaults to metadata. | Equivalent JSON replays. Changed intent returns 409. |
| C20 Atomic execution | [Private coordinator](../../critical/service/commands/atomic.in) owns the Borm scope and all four writes. | Failed evidence rolls back. A consumer compilation probe rejects private symbols. |
| C21 Response projection | [Success enum](../../critical/service/commands/command.in) permits only applied, replayed and confirmed results on their declared actions. | Exact public bodies and closed response schemas exclude storage fields. |
| C22 Startup and contract checks | [Startup](../../../examples/critical/main.in) validates the mount, both version markers and a locking probe. [Contract gate](../../critical/contract_check/verify_contract.blood) checks the generated surface. | An incompatible marker or unsupported lock fails. Mutated contracts fail in release builds too. |

## C23–C30 implementation

| Primitive | Enforcement | Regression check |
|---|---|---|
| C23 Deadlines | [Request limits](../../critical/service/policy/isolation.in) reserve a pool wait. The coordinator checks the budget between Borm calls. | Expiry before evidence rolls back. Recovery never starts a second mutation. |
| C24 Shared admission | [Fleet admission](../../critical/service/policy/fleet.in) locks tenant then principal and uses versioned updates. | A full principal rolls back the tenant debit. A stale update fails closed. |
| C25 Dependency isolation | [Circuits](../../critical/service/policy/isolation.in) separate writes and status. [Publisher permits](../../critical/service/delivery/delivery.in) bound concurrent dispatch. | A failed status lane leaves writes usable. Saturation takes no lease. |
| C26 Worker lifecycle | [Worker](../../critical/service/delivery/worker.in) caps polling and backoff, drains the active delivery and reports quarantine. | Stop during publication finishes acknowledgement without a second claim. |
| C27 Audit | [Evidence](../../critical/service/commands/records.in) uses event IDs and omits semantic input by default. | Inspect the audit bindings and force a failed evidence write. |
| C28 Observability | [Observer](../../critical/service/commands/outcome.in) emits registered operation, status, elapsed milliseconds and server correlation. | Exact serialized shape excludes caller data on success and refusal. |
| C29 Scaffolding | [Example setup](../../../examples/critical/setup.sh) defaults to `state`. | The smaller inventory must contain health and exactly the state pair. |
| C30 CI | [Starter gate](../verify_starters.sh) builds the contract checker and tests both presets with pinned Borm. | Private coordinator, quota and evidence calls must fail from the consumer. Mutated contracts must fail in dev and release. |

See the [runtime and rollout guide](../../../examples/critical/README.md) for settings, audit compatibility and worker ownership.

## C41–C50 · Borm resources

The CRUD example binds one versioned resource per generated package. Change the declaration in [model.in](../../critical/service/commands/model.in) in the generated application, then review the emitted inventory. Keep the archive compatibility preset on its original model.

| Primitive | Enforcement | Acceptance check |
|---|---|---|
| C41 Model shape | Validate the typed Borm table, schema, identifiers and five non-null columns before registration. | A reserved flag or foreign schema fails review. |
| C42 Resource routing | Derive the mount, operation IDs and permissions from the resource. | The devices fixture has no project routes. |
| C43 Scoped persistence | Use verified tenant and matched ID in Borm inserts, reads, updates and tombstones. | A request cannot select a tenant or assign a storage field. |
| C44 Parent binding | Resolve one provisioned parent under a shared lock in the same transaction. | A missing mapping prevents receipt reservation. |
| C45 Relationship grants | Require the ordinary grant plus a distinct parent grant for that action and subject. | Revocation denies access before a write or replay. |
| C46 Write locking | Optionally lock existing rows after reservation and before the versioned mutation. | Stale versions roll back the reservation. Creation retains insert-on-conflict semantics. |
| C47 Input contract | Decode exactly one declared boolean, including escaped key comparisons. | Duplicate keys and other fields fail parsing. |
| C48 Response projection | Expose only the version and declared flag on lookup. | The lookup schema and payload use the same field. |
| C49 Policy inventory | Report model, parent requirement, write locking and projected fields through critical check. | Invalid configurations emit findings and no operations. |
| C50 Regression gate | [Starter checks](../verify_starters.sh) exercise a second model with the Borm recorder and compare default inventories. | Run `sh extensions/borm/verify.sh --borm` without a database. |

## C31–C40 implementation

Generate the optional project lifecycle with `sh examples/critical/setup.sh ../commands crud`. All Critical deployments need the full migration sequence before starting the new build.

| Primitive | Implementation | What to verify |
|---|---|---|
| C31 Resource declarations | [ResourcePolicy](../../critical/service/policy/resource.in) selects complete create, state, delete and status pairs. | A read-only declaration leaves only health and project lookup. |
| C32 Tenant isolation | [Scoped writes](../../critical/service/commands/archive.in) and [lookup](../../critical/service/policy/resource.in) bind verified tenant and route ID. | Changing a tenant header never changes the bound tenant. |
| C33 Field authorization | The reviewed view exposes version and archived. The only writable property is archived. | The [review](../../critical/service/policy/review.in) rejects storage columns. |
| C34 Input contracts | [Preparation](../../critical/service/commands/command.in) and [decoder](../../critical/service/policy/enforcement.in) reject extra fields and bodies on bodyless commands. | Invalid input makes no Borm calls. |
| C35 Transactions | [Coordinator](../../critical/service/commands/atomic.in) uses grant locks, a receipt, version guards and mandatory evidence. | Reject unsupported isolation and automatic retries before registration. |
| C36 Authorization | The generated policy hook checks the exact resource, then a transaction checks its live grant. | A missing grant allows no project query or mutation. |
| C37 Sensitive data | [Records](../../critical/service/commands/records.in) restrict client keys to receipts. Audit and outbox use the generated event ID. | Check bindings and the exact serialized response and observation shapes. |
| C38 Configuration | [Startup](../../../examples/critical/main.in) checks capacity, deadlines, quota mode, port and connection settings. | Invalid settings fail before opening the listener. |
| C39 Diagnostics | [Offline checker](../../../examples/critical/enforcement.blood) emits stable codes and remediation text. | Configuration values stay out of diagnostic output. |
| C40 Regression gate | [CI](../verify_starters.sh) compares reviewed JSON reports, OpenAPI, route and policy contracts. | Review a changed baseline against the intended grant, fields and transaction behavior before accepting it. |

The typed mapping covers projects. To add another model, supply its own reviewed Borm mapping, declarations and tests. The [example guide](../../../examples/critical/README.md#project-lifecycle) describes the HTTP contract and rollout.

### Adding a command

1. Define a pair in the registry. Choose distinct action permissions, stable operation identity, input contract and result projection. Include both actions in binding and registration checks.
2. Add a private scoped mapping that derives the tenant from verified claims. Use typed Borm builders. Keep transaction creation, grant checks and evidence writes in the coordinator.
3. Version every field affecting replay. Preserve earlier receipt meanings and add forward migrations for new evidence. Keep secrets out of descriptors.
4. Extend the OpenAPI projection and independent Blood fixtures. Add a permitted control, a denial with zero mutations and a recovery test to [the enforcement suite](../../critical/service/policy/enforcement_tests.in). Run `sh extensions/borm/verify.sh --borm`.

These mappings cover the generated project resource. Arbitrary application models require their own reviewed declarations. Recorder checks establish ordering and bindings. Verify concurrency, revocation timing and migration privileges against the target backend before deployment.

## Agent handoff

> Implement one numbered task below, including its negative test and a permitted control. Read the listed files and preceding contracts first. Change the generator sources and the reusable framework package, never only the generated app. Preserve Minimal, the Borm lookup starter, the pinned Borm dependency and the public wire contract unless the task explicitly calls for versioning. Use Borm builders and recorder tests. Do not introduce driver queries, finance routines, live database dependencies or a permissive test identity in production. Run the verification steps below. Report the invariant, files, failing case before the change, passing result and any unsupported behavior.

## Target application surface

The following is a design sketch, not Blood syntax. One declaration pairs a write and its receipt lookup. The framework supplies the bodyless, versioned, transaction-bound defaults.

```text
critical.operation("project.archive")
    .resource(ProjectByTenantAndId)
    .submit(POST, "/projects/{id}/archive", require = ProjectArchive)
    .status(GET, "/projects/{id}/status", require = ProjectReceiptRead)
    .change(ArchiveProject)
```

Use a closed action type and checked constructors. The application supplies a verifier, an explicit policy decision for each action, a resource mapping and a mutation description. A missing binding must fail construction or deny. Never expose flags such as skipAuth, unscoped or disableAudit. Keep server-owned operation identity stable across route renames. Distinguish the action used for authorization from the operation used for receipt lookup.

Move shared enforcement out of the generated hp namespace into an optional Critical package copied by [new.sh](../new.sh) only for this profile. Keep the example in [archive.in](../../critical/service/commands/archive.in). Use [workspace.blood](../workspace.blood) and [runtime/package.blood](../runtime/package.blood) as packaging references. Check visibility with a separate consumer package. A private helper inside the same application namespace is insufficient evidence of an enforced boundary.

## C1 · P0 · Validate the complete route set

**Own** [archive.in](../../critical/service/commands/archive.in), [main.in](../../../examples/critical/main.in), [inventory.in](../starter/inventory.in), [contract.in](../starter/contract.in) and [verify_contract.blood](../../critical/contract_check/verify_contract.blood). Add the optional package and a validated operation registry.

1. Bind each method and canonical route pattern to one operation, action, permission, resource mapping, input bound and result set. Reject duplicate identifiers, ambiguous patterns and missing declarations. Permit only reviewed GET /health as public. Account explicitly for router-generated methods such as HEAD if enabled.
2. Finalize after all mounts. Compare both ways with the effective router. Never start a listener with an unclassified route. If the router cannot enumerate final routes, add a narrow inspection hook or restrict construction to a closed registry. Never claim coverage based only on generated JSON.
3. Derive dispatch, inventory, policy and OpenAPI from that finalized value. Emit stable diagnostics containing method, route pattern and missing field. Preserve the independent fixture of expected routes. Check duplicate inventory and policy entries before converting to dictionaries.

**Red test** — mount a second public route after the protected group. Startup and CLI policy validation must both reject it even when it is omitted from OpenAPI. A valid two-operation fixture must produce distinct action grants with one reviewed health route. A Borm lookup project still builds without the package.

## C2 · P0 · Separate identity, action and resource policy

**Requires C1. Own** [command.in](../../critical/service/commands/command.in), [main.in](../../../examples/critical/main.in) and [http_tests.in](../../critical/service/tests/http_tests.in).

Replace Actor.allowed with verified tenant and stable principal identity plus a policy service receiving the registered action and bounded resource reference. Where multiple issuers exist, require a globally unique principal mapping. Never merge equal subjects across issuers. Preserve existing receipt ownership through an explicit migration before changing identity format.

Run transport limits first, verify once, check action permission, parse bounded input and authorize the resource before any receipt disclosure. Recheck current grants on every replay and status request. Deny missing identity or grant with the existing 403. Map provider failure to a sanitized unavailable outcome without entering command execution. Keep provider failures distinguishable from uncertain commits. For state-dependent checks use C3 inside the transaction. Default to no ambient cookie authentication. Require the existing session and CSRF controls before allowing cookie-authenticated writes.

**Red test** — grant submit only. A matching status request returns 403 with zero store calls. Reverse the grants and prove a status-only caller cannot submit. Revoke access after a successful write and ensure retry reveals no receipt. Use a counting fake to prove verification runs once. Keep the existing forged-header test.

## C3 · P0 · Enforce scope inside Borm

**Requires C2. Own** [atomic.in](../../critical/service/commands/atomic.in), [archive.in](../../critical/service/commands/archive.in), [records.in](../../critical/service/commands/records.in), [queries.blood](../runtime/queries.blood) and [atomic_tests.in](../../critical/service/commands/atomic_tests.in).

Replace the public mutation callback taking a general Scope with a constrained change description. Critical internally binds verified tenant, authorized parent if applicable, resource, expected version and state predicates. Restrict mutable columns. Reject attempts to assign tenant, owner, version or evidence fields. Only the coordinator executes those Borm builders. Keep the application callback free of database and network effects. If this requires new Borm capabilities, document the missing API and keep the unsupported operation disabled.

Apply state-dependent authorization as part of the same scoped operation or a suitably synchronized Borm transaction. Do not rely on a prior unrestricted lookup. Keep authorization predicates separate from mutable business preconditions so an already archived project can still yield a permitted replay. Scope status by the verified principal and original operation. No list or create primitive ships until it enforces tenant filters before pagination and server-derived ownership on insert.

**Red test** — two tenants share a resource ID. Assert the bound tenant on mutation and receipt lookup using the recorder. A consumer fixture attempting to construct unrestricted execution must fail for the intended visibility or effect diagnostic. Preserve rollback on zero or multiple rows, failed evidence and stale version. A revoked object grant cannot return a matching receipt.

## C4 · P1 · Bound inputs and outputs

**Requires C1–C3. Own** [command.in](../../critical/service/commands/command.in), [contract.in](../starter/contract.in), [http_tests.in](../../critical/service/tests/http_tests.in) and [verify_contract.blood](../../critical/contract_check/verify_contract.blood).

Preserve the zero-byte body, unique headers and checked version for v1. Define a closed per-action response set including failures before dispatch. Verify no-store for protected responses. Keep status read-only. Redact credentials, keys, principal data, raw paths, payloads and driver errors from logs, traces and metrics. Use operation IDs and bounded outcome codes as labels. Keep durable restricted audit evidence separate.

Before enabling bodies require an explicit media type, byte and nesting bounds, duplicate and unknown field rejection, a typed allowlist and versioned semantic comparison stored with the receipt. A changed semantic input under the same key must conflict. Never reuse an old receipt when equivalence cannot be established. Introduce any change to If-Match semantics through versioned routes and a migration guide.

**Red test** — insert a sentinel internal field and force a provider failure. Neither the public result nor captured telemetry may contain it. Verify no-store on success, denial and unknown outcome. A payload declaration without equivalence rules must fail registration.

## C5 · P1 · Limit work before side effects

**Requires C2 and C3. Own** [pool.blood](../hp/pool.blood), [main.in](../../../examples/critical/main.in) and the coordinator. Reuse [Budget](../../../bloodline/runtime/limits/budget.blood), [capacity controls](../../../bloodline/runtime/limits/capacity.blood) and [weighted quota](../../../extensions/weighted-quota/extension_weighted_quota.blood). Include required extensions only in Critical.

Bound unauthenticated concurrency before expensive identity work. Charge server-defined costs to verified tenant and principal with bounded key storage. Reserve capacity for authorized status recovery. Validate finite worker, pool, queue and time budgets at startup. State the scope of each limit and account for workers and replicas. A process-local counter cannot enforce a fleet-wide quota.

Carry one monotonic deadline through admission, verification, pool acquisition and execution. Release permits on every exit. Return 429 for quota refusal and 503 for capacity refusal before starting work. Update the declared outcomes. After possible commit, only perform a bounded fresh receipt check if time remains. Otherwise return outcome_unknown. Never resubmit automatically.

**Red test** — drive a fake clock past deadline before acquisition and assert no transaction. Expire after possible commit and assert no second mutation. Exhaust submit capacity and confirm the separate status allowance still works. Check permit balance after errors.

## C6 · P2 · Separate durable intent from delivery

**Requires C3–C5. Own** [records.in](../../critical/service/commands/records.in), a forward migration alongside [01_commands.sql](../../../examples/critical/sql/01_commands.sql), and a separate opt-in Borm worker. Leave previously applied migrations intact. Update the migration inventory check when introducing a new migration.

Keep publication outside the command transaction. Give every event a stable opaque ID. Use Borm conditional updates for bounded leases, claim ownership, attempt limits and acknowledgement. Fence stale workers with the claim generation. Require consumer deduplication, quarantine exhausted events and document retention relative to the client retry window. Never publish the raw idempotency key. Keep delivery disabled until a destination and retry policy are configured.

**Red test** — simulate a crash after publication and before acknowledgement. Reclaim the same event ID and reject the original worker's late acknowledgement. Recorder tests establish call ordering only. Require separate deployment qualification before claiming concurrent delivery guarantees.

## Verification for every change

From the repository root with the pinned Borm checkout available, run the relevant failing fixture first. Then run the complete profile gate and check Minimal independently.

```sh
set -eu
sh extensions/borm/verify.sh --borm
work=$(mktemp -d)
./bloodline-cli new "$work/minimal" --starter minimal
(cd "$work/minimal" && blood test api)
```

Use [verify_starters.sh](../verify_starters.sh) for the exact generated project commands. Verify the policy through the same application constructor used by the server. Keep one test per distinct failure. Require the allowed control to reach its intended operation so a blanket denial cannot pass. Record remaining deployment checks separately from in-process results.
