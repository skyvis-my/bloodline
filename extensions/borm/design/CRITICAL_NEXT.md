# Critical enforcement and acceptance criteria

[Research and primary sources](CRITICAL_RESEARCH.md) · [Implemented baseline](CRITICAL_IMPLEMENTATION.md) · [Generated application guide](../../../examples/critical/README.md#critical-commands)

The example now binds grants and receipt ownership to matched actions (C7), checks credentials before provider calls (C8), distinguishes transaction phases (C9) and projects bounded responses and observations (C10). C11 covers process-local admission. C13 checks delivery leases and C14 requires migration-owner evidence. The sections below specify the acceptance criteria for changes to these primitives.

**Current scope** — [C15–C22](CRITICAL_IMPLEMENTATION.md#c15c22-implementation) add a strictly typed state command and its status route. Both require live grants. Archive retains its original bodyless contract and verified claims policy. Restore remains a fixture. New payload formats and resource mappings need explicit declarations.

## Copy this brief into an implementation task

> Implement the selected C-number in this file. Read its dependencies and the listed templates. Add the smallest regression test proving the missing guarantee and a permitted control. Show the initial failure, implement in the generator sources and verify a newly generated consumer. Preserve v1 wire behavior and existing receipt ownership unless the task explicitly versions them. Keep Minimal HTTP-only and Critical opt-in. Use Borm typed builders and the pinned runtime. Keep driver imports, raw query fragments, application transaction handles and domain-specific routines out of Critical. If Borm lacks a required primitive, leave that mode disabled and describe the required capability. Report tests, release build, remaining limits and changed public contracts.

## C7 · P0 · Bind dispatch to the matched operation

**Start here.** Edit [registry](../../critical/service/policy/registry.in), [command](../../critical/service/commands/command.in), [archive](../../critical/service/commands/archive.in) and [contract](../../../examples/critical/profile_contract.in). Test in [HTTP tests](../../critical/service/tests/http_tests.in) and [transaction tests](../../critical/service/commands/atomic_tests.in).

1. Introduce a private operation descriptor with a stable receipt namespace, resource mapping, closed change type and one entry per action. Each entry declares its method, canonical path, unique public operation ID, permission, input bound, result variants and admission class. Keep health separate. Reject incomplete or duplicate entries before opening the listener.
2. Bind the selected action during route registration. Derive permission, execution and recovery from that binding. Remove independent GET/POST decisions from authorization, backend dispatch and admission. Expose only an internally constructed authorized command to the coordinator. Keep route and permission identifiers out of client input.
3. Preserve the existing project.archive receipt identity on both routes. Have the router check pattern conflicts and expose the same registration failure to CLI and startup. Avoid a second parser for router grammar. Replace equality against a formatted inventory string with structured route comparisons.
4. Build a test-only second POST and matching status route over a separate operation. No new production endpoint. Verify both pairs emit correct metadata and choose distinct Borm mappings.

**Acceptance** — grant only the first submit action. The second POST must return 403 with zero store calls. With both grants, the same key on the two operations must produce independent reservations. A status read never mutates. Renaming a path preserves receipt ownership. A duplicate operation ID or equivalent parameterized route fails before serving.

## C8 · P0 · Require current authorization for every disclosure

**After C7.** Edit [example](../../../examples/critical/main.in), [adapter](../../critical/service/commands/command.in), [coordinator](../../critical/service/commands/atomic.in) and [receipt lookup](../../critical/service/commands/records.in).

Reject unsupported credentials and duplicate authorization headers before invoking the provider. Verify once. Require a stable issuer-scoped principal mapping. Keep the existing single-issuer identity format unless a migration explicitly changes it. Combine baseline, tenant, action and object policy with AND. Represent provider outage as a typed refusal instead of a special backend string.

For operations declaring live resource policy, require a Borm predicate or transactionally synchronized policy read. Enforce it on first write, duplicate, status and fresh recovery reads. Separate visibility from mutable business state so a successful archive remains readable by an authorized caller. Fail registration if the required guarantee is unavailable. Do not enable cookie authentication in this task.

**Revocation check** — If a grant can be revoked by changing a non-key field, Borm’s `Lock.key_share()` allows that update on PostgreSQL. See the [row lock compatibility rules](https://www.postgresql.org/docs/current/explicit-locking.html#LOCKING-ROWS). For a synchronized grant read, require a Borm lock that conflicts with the actual revocation operation, such as `Lock.share()` for this case. Hold it through the protected mutation in the same transaction. Before enabling live policy, verify that revocation first denies the mutation and that a mutation holding the grant delays revocation until the transaction ends. A recorder can verify the lock request but cannot establish concurrent behavior.

**Acceptance** — use a counting provider to prove zero calls on unsupported credentials and one on a valid request. Revoke object access after commit. Replays and status must disclose no outcome. Restore access and confirm the original receipt. Equal subject strings from distinct configured issuers must not share receipts. Provider outages cause no writes.

## C9 · P0 · Distinguish preconditions, replay and uncertain commits

**After C7.** Edit [coordinator](../../critical/service/commands/atomic.in), [adapter](../../critical/service/commands/command.in) and [contract](../../../examples/critical/profile_contract.in).

| Evidence | Required decision |
|---|---|
| Definitive refusal before a transaction starts | Unavailable or limited, no receipt recovery |
| Version miss with confirmed rollback | Stale, no evidence or outbox write |
| Matching authorized receipt | Replayed on submit or confirmed on status |
| Same scoped key with different semantic input | Conflict without another mutation |
| Possibly committed, no conclusive receipt or no time left | Unknown, no automatic resubmission |

Track phase only when supported by Borm. Never infer rollback from an error name or missing receipt. Use at most one fresh authorized read after a possible commit. Preserve v1 headers. For a separately versioned status API, correlate the original version explicitly and reserve If-Match for the selected resource's validator. See [RFC 9110 §13.1.1](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.1).

**Acceptance** — inject the same connection error at begin and at commit. Distinguish them only when phase evidence exists. Assert exact transaction and mutation counts. Keep the existing expired-after-commit test.

## C10 · P0 · Enforce safe output and verifiable policy

**After C7.** Edit [responses](../../critical/service/commands/command.in), [contract](../../../examples/critical/profile_contract.in), [contract checker](../../critical/contract_check/verify_contract.blood) and [profile gate](../verify_starters.sh).

Generate allowed status/body pairs from closed per-action results, including early denials, capacity refusals and unknown outcomes. Apply no-store and the same security headers before every protected response leaves the framework. Keep independent expected contract fixtures. Reject duplicate JSON keys in both policy and OpenAPI. Use explicit nonzero failures in both development and release builds.

Allow only stable operation IDs, bounded outcome labels, server-issued correlation IDs and timing in default telemetry. Exclude bodies, raw paths, authorization, cookies, request keys, principal values and driver messages. Keep restricted durable evidence separate. Follow [OWASP logging guidance](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html).

**Acceptance** — send unique sentinel values through success, failure and pre-dispatch refusal. Inspect returned headers, body and captured telemetry independently. A changed permission, extra success field or duplicate policy key must fail verification in both development and release builds. A valid fixture passes in both.

## C11 · P1 · Bound tenant work and reserve recovery capacity

**After C7.** Edit [admission](../../critical/service/admission.in), [server](../../critical/service/commands/command.in) and [startup](../../../examples/critical/main.in).

Separate health, anonymous admission, authenticated submission and authorized status work. Bound provider work before identity exists. Charge aggregate tenant and principal quotas atomically, with bounded cardinality and no partial debit on refusal. Keep process scope explicit. Require a configured shared provider before claiming a fleet-wide limit. Share one monotonic deadline across admission, verification, acquisition and Borm work. Use remaining time where supported. Cooperative checks cannot cancel a blocked driver.

**Acceptance** — multiple principals under one tenant hit its shared ceiling while another tenant remains eligible. Exhaust submission and health capacity independently and verify status recovery. Fail or cancel at each stage and assert balanced permits. An ambiguous commit after expiry stays unknown.

## C12 · P2 · Make payload support an explicit capability

**After C8–C10.** Edit [adapter](../../critical/service/commands/command.in), [record builders](../../critical/service/commands/records.in) and the operation descriptor. Keep the existing zero-byte default.

Require a media type, bounded bytes and nesting, duplicate-key rejection, strict field schema, separate writable-column mapping, response projection and versioned semantic equivalence rule. Reject tenant, owner, permission, version and evidence fields supplied as writable input. Persist equivalence evidence atomically. Define absent, null, ordering and defaults before enabling the operation. Use a forward migration and specify legacy receipt handling.

**Acceptance** — an incomplete descriptor fails startup. Unknown or duplicate fields cause no Borm calls. Reordered equivalent inputs replay. Changed meaning under the same key conflicts. Existing bodyless routes still reject bodies with 413.

## C13 · P1 · Check lease freshness at publication

**Independent.** Edit [delivery](../../critical/service/delivery/delivery.in) and [delivery tests](../../critical/service/delivery/delivery_tests.in).

Read the trusted epoch clock again after candidate selection and before publishing. Bound the publisher timeout by remaining lease time with a safety margin. Decline publication on invalid time or insufficient remaining lease. Preserve conditional generation checks, stable event IDs, quarantine and consumer deduplication. Count a claim even if the worker crashes. Keep delivery opt-in.

**Acceptance** — advance a fake clock past expiry between claim and publish. Expect zero publisher calls. Reclaim with the same event ID and a higher generation. Reject a stale acknowledgement. A timely claim publishes once in the control. These tests do not establish exactly-once delivery.

## C14 · P0 · Verify compatibility before accepting writes

**Independent.** Edit [schema probe](../../critical/service/commands/archive.in), [startup](../../../examples/critical/main.in), [setup](../../../examples/critical/setup.sh) and [migration checker](../../critical/contract_check/verify_contract.blood).

Require a reviewed schema capability version covering the receipt constraints and delivery migration. Prefer migration-owner evidence exposed via a narrow read-only capability record. Bind that evidence to the target schema and expected migration set. Keep the API role without audit/outbox read access. Do not write a fake command at startup or auto-apply migrations. Emit a stable diagnostic and refuse readiness if required evidence is missing, incompatible or unavailable.

**Acceptance** — a recorder fixture reporting only the original migration must prevent serving, even if project and receipt probes succeed. A supported schema passes. No probe reads customer records or requires expanded evidence-table privileges. Independently qualify actual grants and migration ordering before deployment.

## Verification and handoff

Run from the repository root. The profile gate regenerates projects, checks the consumer boundary, runs tests, builds release servers and compares policies with OpenAPI. Use the generated application for behavioral checks. Keep production-only files free of references to test helpers.

```sh
set -eu
sh extensions/borm/verify.sh --borm
work=$(mktemp -d)
./bloodline-cli new "$work/minimal" --starter minimal
(cd "$work/minimal" && test ! -d critical && test ! -d runtime && blood test api)
```

Record the exact failing test, permitted control, final result and any deployment-only evidence still needed. Recorder calls demonstrate ordering and bindings. Live isolation, failover, fleet quotas and publisher recovery need separate qualification.
