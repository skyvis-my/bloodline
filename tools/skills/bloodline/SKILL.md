---
name: bloodline
description: Build, extend, debug and test Bloodline HTTP APIs in Blood. Use for Bloodline workspaces, feature registration, typed guards, validation, service layers, request telemetry, framework changes or performance comparisons. For general Blood language and compiler work use the blood skill.
---

# Bloodline development

Start from the project's declared Blood version, package dependencies and actual framework surface. This skill targets the typed-feature API on Blood 0.0.29. The original v0.1.0 release has a different API. A package version alone may not distinguish them.

```sh
blood --version
blood map --sig 'bloodline.*'
```

If dependencies are missing, run `blood pkg fetch` from the workspace root. If `public_group`, `guarded`, `Mounted` or `commands` is absent, inspect the local definitions before adapting examples. Preserve the project's chosen version unless an upgrade is requested. Use the Blood skill when available for language diagnostics, ownership and service wiring. Otherwise use `blood guide effects`, `blood guide packages` and `blood show`.

## HTTP changes

Use `inspect GET /path` and `routes --explain` to find the owner and resolved policy. Review contract edits with `openapi diff BASELINE.json`, `policy check` and `test --contracts`. Run `bench --smoke` with the application port free. Use `size --json` for release artifacts. See [managed service](../../../examples/sample/transport/managed.blood) for `StrictTimedServe`, `Shutdown` and `serve_managed`. A route timeout needs a timed site. A late response cannot undo a side effect. Keep forwarding headers untrusted unless a transport supplies the actual peer.

## Choose the shortest appropriate path

- **Simplifying existing code** — Trace the active entry point and check installed signatures before adding helpers. Reuse [Bloodline input rules](references/development.md#inputs-and-faults) when their accepted values and failure responses match. Keep domain checks in the feature. Test the boundary where a shorter implementation could change behavior.
- **PostgreSQL** — For a new service using released Borm packages, run `bloodline-cli new inventory --with borm` in a parent directory. In existing services reuse the pinned Borm packages, pool and transaction owner. Use `$bloodline-critical` for durable command replay when available. Check the installed Critical API before adopting examples from a newer checkout.
- **New application** — Run `blood run <skill-dir>/scripts/new.blood -- <new-directory>` with an existing parent. It copies a local library snapshot, lockfile, license and [starter](assets/starter/api/main.blood). If installed separately, supply `--source /path/to/bloodline-checkout`. Run `blood pkg fetch`, `blood test`, then `blood run api.main` in the new workspace. GET /health returns ready on 127.0.0.1 port 18486. POST /projects/7/preview returns 403 until the application supplies a verified guard. The test identity exists only in [tests](assets/starter/api/tests.blood).
- **Existing application** — Find the program's `provide` block, then follow `pair` or `App.mount` to the owning feature. Prefer adding a route there. Keep input types, validation, authorization and handlers together. For a new feature, follow [the typed slice](assets/starter/api/projects.blood) and [composition notes](references/development.md).
- **Optional modules** — Run `bloodline-cli extensions list` first. Use `extensions enable NAME` for a single capability or `packs enable NAME` for a group. On `new`, choose `--starter minimal|rest|borm` and repeat `--with NAME` or `--pack NAME` for optional capabilities. Webhooks bring in HTTP receipts automatically. See [extension guidance](references/business.md#operations-and-recovery).
- **Business commands** — Use `add slice` and `add command` as described in [business slices](references/business.md). Give each action one public typed function. Use `bloodline_core.run` for previews. Generate the model with `add entity stock units:i64`, bind it to verified context and a plan, and call `repo.execute` with a typed policy, validator, invariant and decision. Use domain rejection types and map them in the private HTTP adapter. Workers call the typed function with trusted context. Keep a model probe for each operation and run `verify SLICE`.
- **Guard or telemetry change** — Read [defaults and observability](references/defaults.md). Keep the distinction between application responses and rejections before dispatch.
- **Framework, benchmark or CI change** — Read [repository verification](references/verification.md). Only run the experiments implicated by the task.
- **Nested routes, cookies or uploads** — Read `guides/FILES.md` in the framework checkout. Follow `examples/sample/features/nested.blood` and `examples/sample/transport/files.blood`. Check inherited limits, denial before parsing, no-store headers and sibling isolation. Keep storage authorization explicit on the separate streaming listener. Use `Sessions.authorize` or the `Guarded` layer for session cookies. Verify CSRF and expiry with the injected clock.

## Connect routes to storage

- For a protected Borm list, use `Chain.cursor_service<C,H>()` with `CursorPrepare<C>`. Forward the guard identity and validated window to the backend for `Page.new` and `Page.list`. Use `Chain.cursor<C,H>()` for in-memory handlers. Keep filters and order stable. Test equal sort keys, a changed tenant and the final page. See [query budgets and cursors](../../../extensions/borm/WORKLOADS.md).
- For a write shared by HTTP and workers, follow the [operation guide](../../../extensions/operations/README.md). Verify both callers independently and check the committed effect after replay.
- Review `routes --policies` alongside the mounted admission layer and audit sink. Exercise saturation and recovery using the [collaboration checks](../../../examples/collaboration/README.md#verify).

## Generate and verify changes

Use the checkout's `bloodline-cli` from the target workspace. Run `doctor` to verify the toolchain, `routes` for ownership and `openapi` for machine-readable contracts. Preserve the existing feature layout. For new business actions use the slice workflow below. Preserve existing feature layouts when extending older apps.

For a folder feature, `make controller invoices`, `make validator invoices.create` and `make policy invoices` move unchanged generated functions into separate files. Keep `namespace api.invoices` for those files and `namespace api` for the shared test fixtures. Preserve customized functions if extraction refuses. Uppercase `make policy EditInvoice` creates a standalone permission type and needs explicit wiring.

A business slice uses `add slice finance/invoices`, `add command finance/invoices approve`, `inspect finance/invoices` for JSON, then `routes` and `test finance/invoices` followed by `verify finance/invoices` ([business slices](references/business.md)). Use `dev --fast --once` for a single check or `dev` for a watched REST server. Use `dev --reload --full` to exercise ordinary builds. Do not treat a cached local check as release qualification.

The [development guide](../../../guides/DEVELOPMENT.md) explains locked, typed composition, request and response contracts, and the in-process client. Use `tools/policy.blood` with a reviewed allowlist in CI. Generic middleware alone does not count as a verifier. Review new public paths and the implementation of each guard separately.

## Preserve the feature contract

Choose explicit public exposure with `public_group` only for intended public operations. For one policy-only GET use `guarded_get` and `permit`. For user or tenant data use `guarded<C>` with a verified context and authorize the requested resource. Keep unknown identities denied. The peer benchmark's role header is a test fixture.

Use named captures, typed JSON validation and stable faults. Compare `routes` on 0.4.1. When supported, also compare `routes --detailed` or `app.inventory(true)` before and after refactoring to catch changed operation IDs and body limits. Verify success, missing authorization, wrong resource, invalid input and public-sibling isolation with `http.call_req`. Check response headers and returned fields. Update route snapshots only after reviewing the policy changes.

During iteration run `blood test`. Finish with `blood check`, `blood lint` and a release build of the actual entry point. Tests may skip an unreachable main. Report which behavior ran and which integrations remain unverified.
