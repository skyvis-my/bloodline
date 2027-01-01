# Building a business API

For new actions, [generate a slice](#generate-a-vertical-slice). Define each decision once in a typed Blood function. HTTP and worker callers share that function.

The following example covers an existing API with a shared command URL. A protected command takes a verified identity, an operation and a resource. Bloodline checks the caller before it reads a command, then applies the permission and contract for the selected action. The [runnable example](../examples/sample/features/business.blood) handles one synthetic deal and advances one in-memory revision. It has no external effects, database or durable state.

## Choose what survives a restart

For a preview, call the same decision from HTTP and a worker with independently verified context. For a durable write, follow [Make a decision stateful](../extensions/operations/README.md#make-a-decision-stateful). Retry the same intent and inspect the stored result. If an external service may already have acted, [check its outcome](../extensions/operations/README.md#recover-an-external-action) before sending again.

For a protected collection, [page through the tenant’s records](../extensions/borm/WORKLOADS.md#page-through-a-tenants-records). Recheck access on every page. A cursor tells the query where to resume. A command key identifies a retry, and an ETag identifies a representation or revision. Keep those values separate.

## Try a retry

Run from the checkout with Blood 0.0.29.

```sh
blood run sample.business.main
```

In a second terminal run this function twice. The fixture accepts a role header on loopback only. Never use that header as proof of identity in a deployed application.

```sh
approve_deal() {
  curl -i http://127.0.0.1:18520/api/deals/7 \
    -H 'Content-Type: application/json' \
    -H 'X-Demo-Role: member' \
    -H 'If-Match: "1"' \
    -H 'Idempotency-Key: approval-7' \
    --data '{"action":"approve","data":{"note":"ok"}}'
}
approve_deal
approve_deal
```

Both calls return HTTP 200, `{"revision":2}` and `ETag: "2"`. The second adds `Idempotent-Replayed: true`. Change the note while keeping the key and expect 409. Send the old revision with a **new** key and expect 412. The alias `/v1/deals/7` shares both the authorization rule and the replay scope.

## Establish identity and scope

Use `Identity.new(principal, membership).run(req)` in a top-level verifier. The first callback authenticates the request. The second resolves an application-defined context from that verified subject. Chain `.resolve(stage)` to enrich the context and `.require(check)` to authorize it. Stages run in registration order and stop on the first error. Resolve the tenant from trusted membership and compare the requested resource with that tenant before doing work.

An optional `.verify_with(alternate)` runs only after an explicit `.Denied` from the preceding verifier. Reserve that signal for an absent credential when using alternatives. Return `.Invalid` for a malformed credential. A failed membership lookup or a rejected stage never triggers an alternate. See the [member, service and guest tests](../bloodline/security/identity_tests.blood).

Use `lifecycle(ctx, acquire, release, work, .Some(commit))` for request-owned resources such as a temporary buffer. After acquisition, cleanup runs once on success or error. Only successful work invokes the optional commit callback. Cleanup cannot undo side effects. See the [lifecycle examples](../bloodline/runtime/lifecycle_tests.blood).

## Assemble modules and build links

Use `modules<Member>()` for any number of features sharing a context type. Bind each feature before registering the router. Each keeps its verifier, checks, hooks and limits. Declare every intentionally public route with `.declare(method, path)`. Registration rejects omissions and stale declarations. The optional `modules<Member>(true)` adds a public OpenAPI endpoint. Leave it off for internal contracts.

```blood
let site = bloodline.modules<Member>()
site.bind(move routes)
let inventory = site.inventory_of(0)
let schema = site.openapi_of(0)
let links = site.links()
links.bind("deal", .Post, "/api/deals/{id}")?
let path = links.url("deal", [("id", "7")])?
```

The link calls return `LinkFault`. Build links after mounting all features. Each binding checks that one route matches the method and pattern. URL generation encodes parameter values and rejects missing, extra or duplicate names. Use the same `.links()` on a locked site. See [module registration](../bloodline/contracts/modules_tests.blood) and [link examples](../bloodline/contracts/links_tests.blood).

## Register an action

The following is the registration portion of the example. The verifier produces an application-defined member. The resource check runs before parsing, even for a replay. The action permission runs after selection and before validating the data shape.

```blood
let note = bloodline.Shape.new().text("note", 1, 128)
let catalog = bloodline.AccessPolicy<Member, DealNode, DealAccess> {
    node: node_key, level: level_key, allows: allows
}
let approval = catalog.need(.Approvals, .Edit)
let routes = bloodline.guard("/api/deals", authenticate)
    .commands("/{id}").require(owns)
    .revise_with("approve", move note, move approval, approve).finish()
    .alias("/api", "/v1")
```

The [approval handler](../examples/sample/features/business.blood) returns a revision scope. Calling [`.revise_with`](AUTHORIZATION.md) or `.revise` declares a positive integer `revision` response and makes the entire command set require `If-Match` and `Idempotency-Key`. Chain more revision actions before `.finish()`. Use a separate set with `.command(spec, permit, run)` for unversioned actions. Each `.require` applies to the entire set, including aliases. Startup rejects an empty command set, duplicate action names and command routes without a registered verifier. Use `.limit_body(bytes)` to tighten the route limit. OpenAPI describes alternatives with `oneOf`. Response shapes apply to the entire successful JSON body after hooks.

A handler receives a typed context and an `Envelope`. Decode its data with `env.decode<Approval>()?`. The decoder and schema validator are separate steps. Keep the application type consistent with the declared shape.

- Return `.Reply(response)` for a direct reply or `.Service(key)` to delegate to an application backend.
- A versioned set requires `.Revise(CommandScope { tenant, actor, resource })`. Build these identifiers from verified state. The action is included automatically. The callback prepares the decision and must be free of side effects because it also runs on retries.
- A versioned command needs a backend implementing replay and conditional updates. The example provides `RevisionBackend` for one revision counter. Use a separate gate for each independent resource. The built-in backend does not modify a business record.

## Retry and revision rules

| Condition | Result |
|---|---|
| Identity or resource denied | 403 before command parsing |
| Wrong media type | 415 |
| Ambiguous fields, unknown action or invalid payload | 422 |
| Missing or malformed strong decimal If-Match | 428 or 400 |
| Missing or invalid idempotency key | 422 |
| Same scoped key and identical revision and body bytes | Replay the saved reply |
| Same live key with a changed payload or revision | 409 |
| Identical operation still running | 409 |
| Fresh key with a stale revision | 412 and release the claim |
| Store full with no expired replies | 503 |

The sample retains up to 512 entries and expires completed replies after 60 seconds. Whitespace differences count as a changed request. Keys must be printable ASCII without spaces, up to 128 bytes for this adapter. An outstanding claim remains busy until its owner settles it. Call `complete` or `abort` on every exit when using the low-level store. An abandoned claim uses capacity for the lifetime of the store.

For a JSON operation with no revision precondition, `ReplayStore.once` accepts a verified scope, operation name and typed callback. It retains successful JSON replies with their status and revision. Include any other inputs affecting the result in the scope. Never replay credentials, cookies or responses that require a fresh grant. The store lives in one process and can be shared across its tasks. Restarting clears all history. Independent replicas do not coordinate. Neither adapter can guarantee exactly-once external side effects.

## Request data and errors

| Source | API |
|---|---|
| JSON | `body<T>(req)` rejects ambiguous keys and decodes the type |
| URL-encoded form | `url_form(req)?` then `.decode<T>()` |
| Query | `query_fields(req)?` then `.decode<T>()` |
| Path | `params_as<T>(req, [bind("id", ["id"])])` |
| Headers | `headers_as<T>(req, [bind("X-Team", ["team"])])` |
| Multipart | `form.decode<T>()` for text fields and `form.files` for file spans |

Form, query, path and header values are strings. Convert numeric fields explicitly and check their ranges. Use a closed shape for unknown-field rejection. The ordinary `json<T>` API remains available for existing routes.

Query arguments and `query_fields` accept up to 8,192 raw query bytes and 64 fields. Every field counts, including unrelated names. The HTTP request line may reach its own limit sooner. A route with a query argument now returns 413 by default when either query limit is exceeded. Authorization and earlier contract checks still run first.

`url_form` accepts up to 65,536 body bytes and 64 fields. Both strict readers reject empty fields and duplicate decoded names. Use `QuerySchema.read(req)` for an explicit list of allowed or repeated names. Its defaults match the query limits. A repeated name consumes one field per occurrence. Commas inside a value stay in that value.

Use `app.map_errors(bloodline.business_error)` on a locked site for stable JSON errors. `problem(status, code, message)` supports `.json()`, `.details()` and `.html()`. Use public messages, never raw internal error text. Use `.with_request_id(id)` and `.with_retry_after(seconds)` when appropriate.

## Optional extensions

Use `bloodline-cli extensions` to manage modules. Installed files use the `extension_` prefix. The `bloodline-size/2` JSON report lists them under `extensions`.

The default REST starter uses core APIs. For durable decisions use `new DEST --with borm`, generate a model with `add entity stock units:i64` and [bind it to the verified context](../extensions/operations/README.md#make-a-decision-stateful). The repository owns the transaction and the application supplies the policy and decision. See the [database starter guide](../extensions/borm/README.md). Add individual APIs with `--with NAME` and bundles with `--pack NAME`. Both flags can be repeated. See the [generated catalog](../extensions/CATALOG.md) for choices and dependencies.

```sh
cli="$PWD/bloodline-cli"
"$cli" new ../release-api --starter rest --with weighted-quota
cd ../release-api
"$cli" extensions list
"$cli" extensions enable webhooks
blood pkg fetch
blood test
"$cli" extensions disable webhooks
blood check
```

| Extension | APIs |
|---|---|
| `auth` | `email_routes`, `session_routes`, `Auth.load`, `AuthFault.reply` |
| `trusted-proxy` | `Proxy.trust`, `Transport`, `Proxy.client` |
| `response-cache` | `Cacheable.public`, `Cached` |
| `compression` | `encode_reply`, `serve_artifact` |
| `instrumentation` | `Modules.instruments`, `Instrumented`, `Instruments.expose` |
| `file-storage` | `Storage.open`, `Storage.receive` |
| `image-validation` | `check_image`, `FileRoute.max_pixels` |
| `jobs` | `Jobs`, `JobQuota` |
| `redis-cache` | `RedisCache`, `TieredCache`, `CacheFunction` |
| `weighted-quota` | `Ledger.charge`, `Throttle.charge` |
| `receipts` | `Receipts`, `AuditSink`, `audited_once`, `audited_service` |
| `webhooks` | `DeliveryVerifier`, `receive_once` |

For source modules, the CLI copies every `.blood` file a selected module ships from `extensions/` into the workspace’s `bloodline/` directory. Most extensions are one source and test pair; `auth` is a folder of modules, and each file is vendored under the extension name, so the library can tell installed code from core code. Commit those files with the application. Keep the CLI checkout and vendored framework on the same revision. The API stays under `bloodline.*`. No runtime switch, startup registration or automatic middleware is involved. A fresh starter never inherits the checkout’s enabled modules.

An extension that needs tables keeps its reviewed scripts in `extensions/NAME/sql`. `new DEST --with NAME` copies them to the workspace’s `sql/` directory. For auth, `auth init --preset email-code --store postgres` also stages these scripts. Review them before running `auth migrate`. For Redis the CLI also updates the framework manifest and lockfile. Run `blood pkg fetch` after changing dependencies. The [Critical service pack](../extensions/critical/README.md) stages command-service migrations and adds Borm and weighted quota.

Core includes `Sensitive<T>`, `negotiate`, `last_modified`, `validators_match` and `not_modified`. Evaluate conditional reads after authorization. Automatic response hashing requires the response-cache layer. The CLI accepts the old names `cache`, `observability` and `proxy` as aliases. Enabling `sensitive` is a compatibility no-op on refreshed starters.

Remove application references before disabling a module. The CLI refuses to remove edited files and reports any selections that still require an individually requested removal. In the example, disabling webhooks also removes receipts if nothing else selected them. Commit `.bloodline-extensions` with the vendored sources to preserve explicit and pack selections. Older snapshots with these APIs built in should refresh the core before enabling extensions.

Run `blood run tests/cli/extensions_test.blood` in the checkout to compare release binaries, inspect the emitted LLVM IR for unused modules and run a positive check that exercises trusted proxy diagnostics. Basic guards, single-request quotas, process-local replay, revision checks and workflow metrics remain in core.

## Audit work and reconcile an uncertain result

Use `audited_once(scope, action, req, ctx, apply)` for a typed callback. Use `audited_service(scope, action, req)` with an `EffectHandler` layer when the operation needs application services. Both require a `Receipts` adapter, an `AuditSink` and a clock. Run current authorization and input validation first on every attempt. Choose a static action name. Include inputs outside the body that change the result in the verified scope.

| Handler outcome | What happens to the key |
|---|---|
| `.Applied(saved)` | Audit the result and save the successful JSON response for replay. |
| `.Rejected(fault)` | Release the claim. Use only when no effect occurred. |
| `.Uncertain` | Return 503 with `outcome_unknown` and retain the claim. A matching retry sees 409 while pending. |

The audit sink must acknowledge `Started` before execution. A failure saving the reply or recording success retains the claim for investigation. The `Applied` event describes the handler’s result. A subsequent `Uncertain` means settlement could not be confirmed. Correlate attempts using `operation_id`. This digest is pseudonymous and needs access controls. Fresh attempts receive a nonzero ticket. Replay, busy and conflict records use ticket zero. Checks before admission need separate logging.

For local work, provide `LocalReceipts(store)` with a `ReplayStore`. For shared storage, implement atomic claim, complete and abort operations with unique tickets that fence settlements. Keep pending claims until an authorized reconciler verifies the outcome against the system of record. Complete the original ticket with the confirmed reply, or abort only after confirming no effect occurred. A timeout alone cannot establish failure. A local restart loses claims. The audit sink and the effect are separate writes. See the [service, audit and interrupted storage examples](../extensions/receipts/extension_receipts_tests.blood).

## Receive a webhook

Call `receive_once("notify", req, apply)` from a backend with a `DeliveryVerifier`, `Receipts`, `AuditSink` and clock. Supply a provider-specific verifier that checks the original bytes and signed metadata before returning a trusted scope, event ID and Unix timestamp. The test fixture simulates that decision and must never authenticate live calls.

Bloodline checks freshness on every delivery, allowing 300 seconds of skew by default and a configurable 1–3,600 seconds. Deduplication uses the verified event ID, ignoring caller-supplied idempotency keys. Changed body bytes for the same live event conflict. Set retention to cover the provider’s retry window. Handle out-of-order events with application-managed revisions.

## Limit cost and disclosure

- `throttle.charge(subject, units, now_ms)` charges a server-calculated cost against the same fixed window as ordinary one-unit checks. A denied charge consumes nothing. This local quota cannot reserve or refund shared balances.
- `let value = bloodline.sensitive("private")` prevents ordinary JSON encoding and string interpolation. Use `value.redacted()` for diagnostics. `value.reveal()` consumes the wrapper and returns the underlying value. Call `value.discard()` to consume it without disclosure. The wrapper provides no encryption, memory wiping or protection after disclosure.

## Generate a vertical slice

```sh
cli="$PWD/bloodline-cli"
"$cli" new ../invoices-api
cd ../invoices-api
blood pkg fetch
"$cli" add slice finance/invoices
"$cli" add command finance/invoices approve
"$cli" explain finance/invoices
"$cli" inspect finance/invoices
"$cli" routes finance/invoices
"$cli" test finance/invoices
"$cli" verify finance/invoices
"$cli" openapi
```

The generator extends the starter with a protected scope and separate POST routes. Edit `approve` in `api/finance_invoices_rules.blood`. Its `bloodline_core.run` call checks the verified member against the target, validates the draft and runs the decision. The generated decision only echoes the draft. Keep `post_approve` limited to decoding and response mapping. Workers call `approve` directly after verifying identity. The rules, handler, contract, routes and tests share one namespace and filename prefix. The registry in `.bloodline/slices` supports offline discovery. Verify it against the running application's inventory when editing generated routes manually.

## Verify an operation

The rules file uses a domain error type. Map it to HTTP in the handler. The generated model tests call the domain function directly, switch project membership and check valid, foreign, blank and oversized inputs. The verifier requires a model for each declared action and a shared execution model covering seven transaction and recovery phases. Run `bloodline-cli verify finance/invoices --json > models.json` to retain finite test evidence for the assurance mapper. Check the exit status before using the report. It reports a failing trace and rejects incomplete exploration. Replace the preview assertions with your own business invariants when the decision changes. See the [operation guide](../extensions/operations/README.md) for model limits, transactional rejection and recovery.

## Verification and telemetry

```sh
mkdir -p bin
blood build sample.business.main -o bin/business
(cd tests/integration && blood run integration.business.main -- "$OLDPWD/bin/business")
sh tests/runtime/slice_cli.sh
```

The HTTP test uses a fresh loopback server and two waves of 100 clients. It checks one fresh success among duplicates and one winning update among independent keys. Native pool tests separately exercise contention inside the store and revision gate. Simultaneous clients alone cannot prove parallel execution inside a server.

`Workflow` records bounded outcome counts and stage durations. `RevisionBackend` measures replay checks and revision advances. `MonitorCommands` records POST handling time and denied calls. Record additional stages explicitly when wiring application services. Serve `metrics.expose()` only through an operator-authorized endpoint. The sample exposes none. Use [request tracing](DEVELOPMENT.md#observe-requests) for correlation and downstream propagation.
