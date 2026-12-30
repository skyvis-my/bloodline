# Business slices

Use the [working example](../../../../examples/sample/features/business.blood) and [API guide](../../../../guides/BUSINESS.md).
The loopback example uses a synthetic header for testing. Supply a verified identity source in an application.

## Scaffold with the checkout CLI

Run from the workspace root; `bloodline-cli` walks up to `workspace.blood`.

```sh
bloodline-cli add slice finance/invoices
bloodline-cli add command finance/invoices approve
bloodline-cli explain finance/invoices
bloodline-cli inspect finance/invoices
bloodline-cli routes finance/invoices
bloodline-cli test finance/invoices
bloodline-cli verify finance/invoices
```

Write the decision in `api/finance_invoices_rules.blood` inside `approve(ctx, id, move draft)`. Use `bloodline_core.run` to check the target, validate the draft and run the decision. Keep `post_approve` limited to HTTP decoding and response mapping. Workers call `approve` with independently verified context. The private policy grant reaches the decision. Update the generated postcondition and its negative cases with the domain logic. For mutations use `new office --with borm` and `add entity invoices amount:i64`. Bind the generated model to verified context and a scoped plan. Call `repo.execute` with current policy, validation, invariant and decision. Use `repo.project` for reads. Commit the claim before sending and use inquiry after uncertainty. Keep the generated execution test and each action probe. Use `verify finance/invoices --json` for an assurance report. Distinguish modeled behavior from live tenant and role checks.

The slice inherits the projects guard through `.scope()`. The second command adds a protected POST action. `inspect` prints the slice manifest as JSON and lists all slices when called without a path. `routes` prints its methods and paths, and `test` runs its tests.

A positional with a `/` is a slice path, so `test invoices` stays a `-k` substring while
`test finance/invoices` asks the inspector which test covers that slice. A slice is one namespace
written across flat `api/<stem>_rules.blood`, `_handler`, `_contract`, `_routes` and `_tests` files
(`finance_invoices` for the path above), keeping rules, handler, contract and routes together. The
generator records the slice in `.bloodline/slices/<namespace>/<name>.json` — slice, files, commands,
routes and the `test_filter` `blood test -k` value — alongside the source files. Run `inspect` before editing unfamiliar slices. Check the registered
OpenAPI routes too, since manual edits can make a manifest stale.

## Request boundaries

- Verify the credential with `Identity.new(verify, resolve).run(req)`. Resolve the tenant from verified membership. Use `.require(check)` for ownership. Only use `.verify_with` if Denied explicitly means the next verifier may try.
- Use `lifecycle(ctx, acquire, release, work)` for resources that must be released on every return. Cleanup does not undo side effects.
- Use `modules<C>()` and `.bind(move feature)` for multiple features with the same context. Declare public exceptions explicitly. Check `.inventory_of(i)` and `.openapi_of(i)`. Build `.links()` after the last mount.
- Read JSON with `body<T>`, query and URL form values with `query_fields` and `url_form`, path and header bindings with `params_as<T>` and `headers_as<T>`. Multipart `Form.decode<T>()` reads only text fields.

## Operations and recovery

Run `bloodline-cli extensions list` first. Install a capability with `bloodline-cli extensions enable NAME` or `new DEST --with NAME`. See the [extension catalog](../../../../extensions/CATALOG.md) for dependencies and packs. Use `extensions enable critical` for the standalone runtime, `packs enable critical-service` for the command-service package without migrations, or `sh examples/critical/setup.sh DEST` for the reference application. Webhooks install the HTTP receipts dependency automatically. Commit the vendored source and `.bloodline-extensions`.

- Sign-in is opt-in source, never a middleware. `email_routes(prefix, origin)` and `session_routes(prefix, verify)` mount the four endpoints; bind the account, challenge, session and mail ports the module declares and keep its test sink out of production. Only the two email POSTs are public. Read [extensions/auth/OPERATIONS.md](../../../../extensions/auth/OPERATIONS.md) for the secrets, the numbered migrations and the rollback rules.

- Use `audited_service` for capability-dependent work or `audited_once` for typed callbacks. Supply `Receipts` and `AuditSink`. Return `.Uncertain` after an ambiguous timeout. Never release a claim without confirming no effect occurred.
- For incoming events, supply a provider-specific `DeliveryVerifier` and call `receive_once`. Keep test verifiers out of deployed handlers.
- Use `sensitive(value)` to block incidental JSON and display. Use `Throttle.charge` for weighted local quotas. See the [guide](../../../../guides/BUSINESS.md) for limits and examples.

## Command surface

`bloodline.guard(prefix, verify)` yields a `Feature<C>` the application owns: `C` is the app's own
context type, produced per request by the verifier. `feature.commands(path)` starts one POST route
and returns a linear `Commands<C>`; add each action with `.command(spec, permit, run)` and close the
set with `.finish()`. `.after(hook)` appends a response hook for the set and `.limit_body(bytes)`
tightens its body cap; hook ordering is in [composition notes](development.md).

- **Envelope** — the body is exactly `{"action": ..., "data": ...}`. Duplicate `action` or `data`
  keys, a missing or non-object `data`, a field of the wrong type and an action no command declares all
  answer 422. A missing or unsupported JSON content type answers 415.
- **Per action** — `spec` names the action and its input and output shapes; the input shape is
  validated against `env.data` before your handler runs, and the handler decodes typed fields from the
  envelope (`env.decode<T>()` in the sample). `permit(req, ctx)` is an explicit check for that action
  alone. `run(req, ctx, env)` returns a `bloodline.Decision`: `.Reply(res)` for an in-process answer,
  `.Service(key)` for any `Backend`, or `.Revise(CommandScope { tenant, actor, resource })` for the
  replayed write. `.versioned()` accepts only `.Revise`; `.Reply` or `.Service` on a versioned set, or
  `.Revise` on a plain one, is Internal rather than a silent fallback. Derive the scope from verified
  application state and give `resource` a stable type prefix when aggregates share one store — the key
  is hashed from tenant, actor, resource and action, and an empty field is Denied rather than widened.
  A versioned set therefore needs the application's revision backend; `bloodline.Unconfigured`, which a
  plain slice may keep, answers Internal.
- **Registration refuses unsafe sets** — a command route with no verifier, no actions, or a repeated
  action name fails `App.register` with `RouteConflict.InvalidPattern`. Generated slices do not install
  their own verifier: `.scope(prefix, api.<stem>.routes)` is appended to the chain `api.projects.routes`
  returns, so the operation inherits the existing projects guard, and generation stops when
  `api.projects` declares no guard to inherit. Do not add a second guard or a verifier that always
  passes to get past a refusal — see [main.blood](../assets/starter/api/main.blood). The starter
  default denies, so a fresh protected action returns 403 until a real identity source is supplied;
  the generated tests rebuild the whole application under `bloodline.locked(api.projects.routes(guard))`
  and call it in-process, so denial, a foreign tenant, an invalid body and success all run through real
  registration. Assert the denial.
- **Replies are checked** — a 2xx whose content type or body does not match the action's output shape
  is replaced by an uncached 500, so an accidental shape drift cannot leak.

## Order of checks

| Stage | Behaviour |
|---|---|
| Authorize | `permit` runs under the typed context before the input shape, the replay map, or any state. Denial touches nothing. |
| Bounded replay | Concurrent identical requests produce one fresh advance. Others get a 409 while it is busy or the saved status, JSON body and ETag with `Idempotent-Replayed: true`. Changed content on the same key produces 409. |
| Stale revision | A fresh key naming an older revision produces 412. Release the claim. |

`.versioned()` requires a single strong decimal `If-Match` and one `Idempotency-Key` of 1–128 printable
ASCII bytes without spaces. Missing and malformed preconditions produce 428 and 400 respectively.
The handler prepares the scope. Leave revision comparison to the backend so a completed retry can
still succeed with its original tag. The sample returns `stale_revision` on 412. For standalone
conditional writes without replay, use `require_revision(req, current)` and `etag(mut res, version)`.

## Nothing is durable

The sample retains 512 completed or outstanding records. Completed replies expire after 60 seconds.
An outstanding ticket stays busy until its owner settles it. Always complete or abort a raw claim.
The store can be shared across tasks in one process. It cannot coordinate replicas or survive a restart.
Never promise exactly-once external writes. The sample advances one in-memory revision.

## Contention tests

[tests/integration/business.blood](../../../../tests/integration/business.blood) races `100` clients and is the shape to copy. Cover
both directions:

- **Duplicate contention** — 100 clients, one key, one body, one revision. Assert exactly one fresh
  advance, that every other reply is the byte-identical replay carrying `Idempotent-Replayed: true` or
  409 busy, and that a later write at the old revision gets 412.
- **Stale competing** — 100 distinct keys racing one revision. Assert exactly one advance, every
  loser 412, and that the revision moved once.

`bloodline-cli test finance/invoices` runs the slice; report which race actually ran, since these
prove single-process behaviour only. Keep the denial, wrong-resource and invalid-input checks under
**Preserve the feature contract** in `SKILL.md` alongside them.
