# Critical extension and service pack

Install the runtime in a new REST app with `bloodline-cli new shop --with critical`.
Use `--pack critical-service` for the command package. Neither selection creates,
updates or removes SQL files. The application owns its database schema.

The [Critical example](../../examples/critical/README.md) owns the HTTP application,
authorization hooks and migrations. Run `sh examples/critical/setup.sh ../commands`
from the repository root for the state write and receipt lookup.

The service pack binds each action to its HTTP contract when it mounts the
route. State writes accept one required boolean under the configured field
name, with a 256-byte limit. Status, lookup and other commands accept no
body. Command routes reject query parameters. The actor must match the
method, route and resource before JSON validation. The transaction still
checks the current database grant on every write, replay and status read.

State results and CRUD lookups use closed JSON shapes. Archive, restore,
create and delete retain their text replies, restricted to the decisions
declared for that action. Bloodline validates these labels after response
hooks. All profiles pass the strict route audit without write exceptions. Run `sh extensions/borm/verify.sh --borm` to compare the generated
profiles with their reviewed contracts and `sh extensions/borm/verify.sh --starters`
to exercise the state service over HTTP against PostgreSQL.

For an existing standard API starter, choose the installation that fits the application.

| Command | Installs |
| --- | --- |
| `bloodline-cli extensions enable critical` | The standalone [Critical runtime](runtime/) for an application that owns its commands and schema |
| `bloodline-cli packs enable critical-service` | The command-service package, Borm and weighted quota |

Both choices use the package name `critical` with different public APIs.
The CLI refuses to replace an explicitly selected runtime with the service
or install both together. Review callers before switching between them.
For an API that used the previous `extensions enable critical` behavior,
choose `packs enable critical-service` to keep the service API. Existing migrations stay with your application.
Enable `receipts` separately if the API uses HTTP receipt helpers.

Run `blood pkg fetch` and `blood check` after installing. Blood fetches the pinned Borm packages from
GitHub using the generated lockfile. The application composes routes, configures
authorization and applies reviewed database migrations.

The [command coordinator](service/commands/atomic.in) owns durable receipt claims
and settlement in the business transaction. Use the [HTTP receipts extension](../receipts/)
for separate HTTP operations such as [webhook delivery](../webhooks/). Wrapping a
Critical command with an HTTP receipt claim creates two independent records of the
same operation.

## Call a keyed service operation without HTTP

In a generated Critical service, a trusted worker calls `critical.execute_operation` inside the same Borm session and transaction provider as the server. Pass the application's shared limits, an independently verified principal and the same policy used by HTTP. The [PostgreSQL test worker](../../tests/runtime/critical_operation.blood) shows the complete binding.

```blood
let input = critical.OperationInput { key: request_key, expected: revision, state_value: .Some(true) }
let outcome = critical.execute_operation(state, principal, .SetState, resource, move input, permit)
```

The actor, resource and typed input go through the same preparation and coordinator as HTTP. Supply the original key and revision for status inquiries and omit `state_value`. Only keyed actions are supported. The CRUD lookup uses its read route.

A preflight error is `.Err(.Denied)` or `.Err(.Invalid)`. A returned `.Ok(decision)` reports the coordinator decision, including live denial, conflict or stale version. Only `.Applied` reports a fresh committed mutation. Reconcile `.Unknown` with the original identity. Applied writes commit the receipt, state, audit and outbox together. The service does not persist a refusal audit on rolled-back transactions. Keep refusal telemetry separate.

## Commerce runtime

The [runtime package](runtime/package.blood) provides PostgreSQL command receipts, tenant scoping,
retry decisions and recovery. The application owns authorization and migrations.
Use [critical.run](runtime/commands/run.blood) to acquire a pooled connection,
open a transaction, resolve the receipt and commit or abort each attempt.
Prepare the command once before calling the runner.

Construct options with `critical.run_options(mode, started, total_ms, replay)`.
Use `.DecisionOnly` for a decision or `.Representation(seconds)` for a
stored response. The latter requires a keyed write and a bounded retention
window. For a single-use upload grant, `critical.run_unkeyed_write` selects
decision-only behavior and rejects any supplied command key.

The trusted database adapter now supplies three callbacks in place of the
old single `Action<E>` callback. Recheck scope on every invocation. Each
callback can return `.Reject` or `.Database`. The compiler restricts its
other choices according to the transaction decision.

| Callback result | Allowed success path |
| --- | --- |
| `Applied<E>` | Return `.Complete` after writing evidence and outbox entries on the same connection. |
| `Replayed<E>` | Return `.Continue` for authorized receipt lookup or `.Refreshed` for a current view. |
| `Confirmed<E>` | Return `.Continue` to disclose the decision. |

`run_unkeyed_write` takes just the applied callback. A confirmed abort can invoke the adapter again,
so keep external calls outside it. On `.Failed(.Unknown)`, reconcile with the
original command identity before taking further action.

See the [Commerce adapter](../../examples/commerce/admin/server.blood) and
[database requirements](../../examples/commerce/guides/CRITICAL.md).

The CLI installs [critical](runtime/) with the [Borm session adapter](../borm/session/driver.blood). For an application with its own workspace, stage both members as `critical` and `borm_db`. The [commerce runner](../../examples/commerce/run.sh) shows the layout.

### Upgrade an existing caller

`critical.Listing.order` now takes a `critical.Sort`. For a fixed column, replace
`order: "id"` with `order: critical.sort_field("id")?` in a function returning
an option. For a caller-selected order, use
`critical.stable_order(raw, ["created_at", "id"], "id")`. For example,
`-created_at` sorts newest first with `id` as the tie-breaker. Handle
`.None` as invalid input. Both the selected field and the unique column must
appear in the route's allowed list.

Open a shared `borm_db.Pool` at startup and pass it to `critical.run`. Each callback borrows the same `mut db: borm_db.Session` for its attempt. Pass a Borm statement to `db.query(statement)?` or `db.exec(statement)?`. Use `borm_db.cell(rows, row, column)` to read a result. Handle `borm_db.Error` through `Fault.from_store`. The adapter retains SQLSTATE for retry classification and excludes driver messages from public errors.

For workers outside `critical.run`, acquire one session and immediately register `defer pool.release(move db)`. Release rolls back unfinished transactions. The pool owns the connection. Keep external calls outside the database transaction and preserve unknown commit outcomes for reconciliation. See the [worker](../../examples/commerce/storefront/worker.blood) and [transaction tests](../../examples/commerce/storefront/qualification.blood).

Run `sh examples/commerce/run.sh blood test critical` from the repository root to test the package.

The [service renderer](render_critical.blood) copies the portable core and key validation
into standalone projects. It renders [Decision](runtime/decision.blood) with the
`//%crud ` lines enabled only for CRUD projects, where `ProjectView` exists.
The generated service uses the Borm transaction provider in its workspace.

## Local delivery

[deliver_local](runtime/commands/tasks.blood) returns a `LocalDelivery`. It opens its own
transaction on an idle connection and commits the inbox claim together with the bound effect.
The effect must change exactly one row, so scope it to the task ID.
A wider or no-op statement rolls the transaction back and
returns `Internal`, which leaves the task in the outbox for redelivery. A first delivery
returns `Applied`. The same tenant, subscriber, task and payload digest returns `Replayed`
without running the effect again. A changed payload under the same task returns `Conflict`.
Investigate the receiver's recorded outcome before retrying. An expired or replaced lease
returns `Stale`. `Unknown` after commit means the claim and the effect are both durable or both
absent. Let the lease expire and check the inbox again on redelivery.

Use `outcome.settlement()` to select the acknowledgement. It returns `Done` for
`Applied` and `Replayed`, `Quarantine` for `Conflict` and `Retry` for `Internal`.
Both `Stale` and `Unknown` return `None`. Leave the task untouched in either case.

deliver_local does not retire the outbox task. Acknowledge with `settle_task` once the consumer
has recorded the outcome, and expect a crash before that acknowledgement to arrive as a second
attempt that replays. Claims stay until the database owner runs
`critical.retire_inbox(tenant, subscriber, cutoff, batch)`, which removes at most 1,000 rows per
call and skips locked rows. Choose a cutoff past every producer retry and replay window for that
subscriber; a retired claim lets a later delivery of that event apply again.

## Prevent duplicate business actions

Apply migration 08 with the migration owner. Grant the runtime `SELECT, INSERT` on `hp.business_claims`. Supply a stable `OperationInput.business_id` or the `Business-Id` header alongside the request key, including on status requests. The tenant, operation, resource and business ID identify one action across authorized actors. A second key for that action conflicts. The claim rolls back with a failed change. Keep claims for the lifetime of the business obligation.

Omission preserves request-key-only behavior for existing callers. For operations that require this guarantee, derive or verify the identity in trusted Blood code and reject omissions. An arbitrary client identifier cannot enforce a business rule. PostgreSQL stores the unique claim in the same transaction as the receipt, change, audit and outbox.
