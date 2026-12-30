# Share one business operation across callers

Use one typed Blood function per business action. Its public entry point takes verified context, target and draft. The generated preview uses `bloodline_core.run`. For writes, keep the policy, validation, invariant and decision together in `bloodline_core.transact`. The HTTP adapter decodes the request, calls the function and encodes the result. Workers call the same function directly.

## Generate a callable command

Start with the REST template. Replace the slice path and verb with your own.

```sh
bloodline-cli new office
cd office
blood pkg fetch
bloodline-cli add slice finance/invoices
bloodline-cli add command finance/invoices approve
bloodline-cli explain finance/invoices
bloodline-cli test finance/invoices
bloodline-cli verify finance/invoices
```

Edit `approve` in `api/finance_invoices_rules.blood`. The generated preview returns the validated draft. It makes no durable change. Replace the preview decision with your rule and update the response contract and tests if its shape changes.

```blood
pub fn approve(ctx: api.projects.Member, id: u64, move draft: ApproveDraft) -> Result<ApproveDraft, Rejection> {
    bloodline_core.run(ctx, id, move draft, permit_project, validate_approve) { grant, move valid =>
        let result = move valid
        if !invariant_approve(grant, result) { return .Err(.Invariant) }
        .Ok(move result)
    }
}
```

A worker with a verified member can use the same entry point without constructing a request.

```blood
let draft = api.finance_invoices.ApproveDraft { note: "reviewed" }
let result = api.finance_invoices.approve(member, project_id, move draft)
```

The starter denies HTTP requests until you supply a verified guard. HTTP checks project access before decoding the body. The typed function checks it again before validation, so keep this shared policy pure and cheap. A direct caller must establish identity independently. The starter checks project membership only. Add action permissions and resource checks for your domain. For a write, recheck mutable permissions against current state inside the transaction.

The slice declares `Rejection` in its rules file. The adapter maps it to `bloodline.Fault` in `to_fault`. Keep business errors in the domain and propagate infrastructure failures with Blood's `fails` mechanism. The executor never converts a failed write into a business refusal.

## Verify the decision

`bloodline-cli verify finance/invoices` checks that every manifest action has a collected model test. It then runs Blood's test-only `verify.Model` against the generated functions. Each preview explores two access states and fourteen transitions. Switching projects, zero and foreign IDs, blank, boundary and oversized notes, and valid calls must all match an independent expectation. The state limit is eight. A truncated exploration fails. A violation prints the action sequence.

The second model exercises the same executor as the Borm adapter using in-memory records. It explores 63 edges across seven phases with two records, two callers and a worker. It distinguishes a review with capacity held from one with capacity already restored. Each edge rebuilds a representative state. It checks state and outbox publication, stale versions, duplicate work, changed input, rejection, timeout, inquiry and contradictory evidence. This abstraction omits worker scheduling, arbitrary histories and database concurrency. Change the probe and model when replacing the preview. To check persistent behavior, include the aggregate and caller in the model state and compare each actual result with a separate transition rule. The [delivery model](../../tests/runtime/operation_model.blood) demonstrates eight states and 62 transitions for a single retry key, including a lost reply, stale worker, repeated submission and conflict. These are finite models. They cannot establish safety for unmodeled states or live network interleavings.

For older apps, update the library and REST starter together. Include `bloodline_core` as a workspace member and an API dependency with no capabilities. Add `verify` with `blood pkg add --test verify` in the API package, copy the [test helper](../../tools/skills/bloodline/assets/starter/api/operation_tests.blood), and port each slice's project policy, error mapping and probes. The CLI refuses to append a typed command when required declarations are missing.

## Record the checks in CI

```sh
bloodline-cli verify finance/invoices --json > models.json
blood run "$BLOODLINE_ROOT/tools/assurance/map.blood" -- all models.json > review.md
```

Set `BLOODLINE_ROOT` to the framework checkout. Keep the verification exit code. An absent model or compilation failure can stop verification before a report exists. The report uses `bloodline-evidence/1`, includes the compiler, source and model fingerprints, and omits raw traces. A passing finite model supplies executable test evidence only. Deployed authorization, tenant isolation and other controls still need independent evidence.

## Make a decision stateful

```sh
bloodline-cli new office --with borm
cd office
blood pkg fetch --frozen
bloodline-cli add entity stock units:i64 frozen:bool label:str
bloodline-cli add slice warehouse/stock
bloodline-cli add command warehouse/stock reserve
bloodline-cli explain warehouse/stock
bloodline-cli verify warehouse/stock
```

The entity generator writes a Blood model, its Borm queries and a matching migration. It supports one to ten fields of type `i64`, `bool` or `str`. Tenant, workspace, ID and version belong to the repository. The command starts as a preview. Replace its decision with a call to the bound repository after the host has verified identity. Keep the decision independent of HTTP and reuse it in workers and tests.

```blood
let .Some(repo) = bloodline_store.Stock.bind(ctx, p) else { fail sql.Error.Usage }
repo.execute(intent, amount, policy, validate, conserved, reserve)?
```

See the [compiled example](../../tests/runtime/work_check.blood) for the callback types, host providers and the matching in-memory fixture. The host supplies a Borm session, transactions and trusted time. Only the typed decision changes business data. The repository rechecks authority, locks the operation and loads 1–32 rows in ID order. It writes changed rows, the receipt, audit entries and any effect in one transaction. Use `repo.project` for authorized reads and return only the allowed fields.

### Provision a new database

Set `BORM_DB_URL` for the migration owner and point `HP_BORM_CLI` at the [pinned CLI](../borm/fetch-cli.sh). Review `bloodline-cli migrate plan`, run `bloodline-cli migrate apply` and inspect `bloodline-cli migrate status --json`. Use a separate runtime role. The [live fixture](../../tests/runtime/borm_units.sh) shows the grants, seed data and index check. Its loopback transport settings are test-only.

Provision an operation in `hp.bl_operations` with the plan's tenant, workspace, action, root, model name, compact sorted resource IDs (for example `[2,9]`) and policy version. Provision its entity records and grant each actor only the needed lanes in `hp.bl_grants`. The lanes are `read`, `write`, `deliver` and `review`. Actor and tenant IDs must be canonical positive decimal values. Expiry uses Unix seconds. A missing grant denies access. Keep grant administration separate from the runtime role. Keep operation bindings stable through the replay and recovery horizon.

The [schema](../borm/work.sql) stores receipts and audit history separately from live rows. The migration creates new tables. It does not import older serialized journals. Drain pending work and preserve existing replay keys, outcomes and audit history before switching an existing deployment.

Resolve authority from trusted current state. `authorize` checks target, authentication and expiry. `approve` additionally checks maker, ceiling and delegation. The policy must check the actor's permissions on every related resource. Use a stable business identity across authorized actors and keep the same retry key and input after an uncertain commit. Receipts compare a fingerprint of the encoded typed input. Keep serialization stable across releases. Minimize effect payloads because they are stored for recovery.

## Recover an external action

Call `repo.claim` and wait for commit before invoking the provider. Keep `job.ticket()` for completion. A send job exposes the scoped reference and typed payload to `job.send`, which consumes the job. An inquiry job exposes only `job.inquire` for provider access. Give each callback only its own service capability. Preserve tenant, action, root and business ID at the provider. After an ambiguous provider response, supply `.Unknown` and leave the reservation pending. Submit the ticket and authenticated facts with `repo.finish(.Worker(ticket), fact, compensate, invariant)`. Stale workers cannot complete a later generation.

Schedule claims from a trusted worker using durable time in seconds. The first inquiry becomes eligible after 15 seconds. Delays double up to the eighth claim, then outstanding work enters review on the next due sweep. A definitive decline runs the domain compensation and invariant in the same transaction. Conflicting evidence enters review. Use `repo.finish(.Review(business), fact, compensate, invariant)` under an independent review grant. The originator and latest worker cannot resolve their own case. A confirmed effect cannot be automatically reversed. The host owns scheduling, provider authentication, idempotent delivery and escalation.

Run `sh extensions/borm/verify.sh --starters` in the framework checkout for live PostgreSQL rollback, concurrent replay, process restart and compensation checks. The slice evidence covers finite models only.

## Existing extension integrations

For audited changes or external work, install the helpers in your app. This leaves the generated entry point unchanged.

```sh
bloodline-cli extensions enable operations
blood test -k 'operations '
```

The [book reservation example](../../examples/extensions/individual/operations/main.blood) calls `reserve` from a direct test and a guarded HTTP backend. The typed decision uses `operations.change` under the book lock to check current ownership, stage the mutation and record its outcome. A returned rejection discards staged changes before the audit callback runs. A propagated failure, including audit failure, publishes nothing. The callback may mutate the aggregate, so restrict its writes to audit data. The example counter demonstrates ordering only.

Keep the HTTP guard. Resolve the member from verified context and load the tenant-scoped resource inside the transaction. A worker must establish its own authority. Never trust client-supplied grants. The extension requires callbacks, but cannot validate their honesty.

## Responsibilities inside an operation

| Need | Function in bloodline.operations | Caller responsibility |
| --- | --- | --- |
| Read selected fields | `query(state, authorize, project)` | Return only allowed data. None skips projection. |
| Change an owned aggregate | `change(mut state, authorize, apply, record)` | Supply an isolated clone, current authority and audit writer. |
| Replay a successful local change | `once(mut slot, input, conflict, apply)` | Select a separate staged slot per tenant, actor, action, resource and key **after** authorization. Compare canonical typed input. Keep live keys. |
| Stage a small value | `atomic(mut state) { mut staged => ... }` | Use an isolated clone. Only an outer `.Ok` publishes the clone. An `.Err` or propagated failure discards it. |
| Send one external step | `dispatch(mut store, claim, send, complete)` | Commit the claim first. Persist the stable identity and prevent a second send while uncertain. |
| Resolve an uncertain step | `recover(mut store, pending, inquire, complete)` | Supply lookup authority only. A missing fact keeps the existing hold. |

For a database command, use the existing transaction. With [Critical](../critical/README.md), check authorization inside **each** attempt before receipt access, and run local mutations and audit on the supplied connection. Keep one owner for replay and commit. Never wrap a connection in atomic or send external effects from a retried transaction.

## External work

The [step tests](workflow_tests.blood) demonstrate a lost reply. Dispatch returns Idle when there is no claim, Pending for unknown evidence, Settled when completion succeeds and Stale when the conditional write loses. Recovery returns the same four outcomes and never receives a send callback. Call `observe(current, fact)` on authenticated terminal facts for the same provider identity. The first fact becomes `Known`. Absence preserves the current state. An incompatible fact moves it to `Review`, which remains until a separate manual decision. Persist that state and block further automated action while it is under review. The callback must atomically check the claim generation and persist its result. Reconcile even if a worker died before returning a status. Never convert a missing provider record into a rejection without authoritative evidence.

Use separate Blood services for sending and inquiry. These helpers sequence callbacks. Durable storage, timeouts, provider deduplication and scheduling belong to the host. The extension supplies no competing job queue or receipt table.
