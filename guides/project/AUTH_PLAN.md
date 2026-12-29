# Bloodline Auth design and benchmark plan

Design targets for Blood 0.0.25. See the [implemented extension](../../extensions/auth/README.md) and [functional comparison](../../bench/auth/README.md). The loopback benchmark covers anonymous denial. Authenticated workloads remain open.

Ship an optional first-party extension. A new app can install one working sign-in flow. An existing app can keep its users, permissions and routes and adopt only session verification. Both use the same typed guards, route inventory, faults, tests and telemetry as any other Bloodline feature.

## The first five minutes

Proposed CLI for a fresh starter with a configured PostgreSQL connection and local mail sink.

```sh
bloodline-cli extensions enable auth
bloodline-cli auth init --preset email-code --store postgres
bloodline-cli auth plan
bloodline-cli auth migrate
bloodline-cli auth doctor
bloodline-cli routes --explain
```

Enable installs source only. Init generates an app-owned composition file, adapter bindings, migration files, environment template and a protected example. Repeating init must preserve edits. Plan prints the route and public-policy diff, required services, tables and pending migrations without secrets. Review public additions explicitly. Migrate applies only reviewed pending versions under a lock. Doctor checks configuration, schema compatibility and service readiness. Startup never changes schema. Development fixtures must fail production validation.

Start the app through its usual entry point. Request a code, retrieve it locally, verify it, read the session, call the protected example and sign out. A fresh request with the old cookie must be denied. Generate this as an executable integration test. Target five minutes from a prepared starter and record prerequisite setup separately.

## Composition contract

Build presets from ordinary Blood modules. Make the selection visible in source. No runtime plugin loader. The following is pseudocode for the intended public surface.

```text
auth = email_code(accounts, challenges, mail, limits)
       + stored_sessions(session_store, clock)
       + browser(cookie_policy, trusted_origins)
app.mount(auth.routes("/auth"))
orders = guarded<OrderContext>("orders", "/orders", order_gate)
order_gate = Identity.new(verify_session, resolve_order_scope).require(same_tenant)
```

[Identity](../../bloodline/security/identity.blood) stores capture-free functions. Generate a top-level gate that runs the pipeline on the request. First prove how a database-backed verifier obtains request-scoped services and effects under the actual guard signature. If needed, add a narrow service-aware guard entry point with the same denial semantics. Do not hide connections in globals or trust identity headers.

| Module | Owns | Can be used without |
| --- | --- | --- |
| Subject | Stable application subject ID, method and authentication time | HTTP, user table, roles |
| Account directory | Resolve a verified external identity to a subject, enforce uniqueness | Built-in profile schema |
| Email code | Issue and consume challenges through a delivery port | Passwords, social login, UI |
| Stored sessions | Create, resolve, expire and revoke sessions | Email, account creation, built-in endpoints |
| Browser | Cookie transport, origin and CSRF checks | A particular sign-in method |
| HTTP feature | Typed inputs, fault mapping, public and guarded routes | Generated UI |
| Application policy | Membership, tenant and resource checks through [existing authorization](../AUTHORIZATION.md) | Auth-owned roles or organization tables |

Expose typed service operations for custom handlers. Apply method limits, challenge consumption and session rules inside the service. Apply browser protections before dispatch through a shared adapter. Keep credentials out of returned subject types. Generate a small typed client from the selected contracts and a plain form example. Do not require a frontend runtime.

Each module declares required and provided services, owned schema versions, routes, public exposure and event types. Resolve dependencies deterministically at generation time. Reject cycles, missing or ambiguous providers, duplicate routes and table conflicts before writing files. Removing a module produces a reviewed diff and retains data. Never drop tables automatically. Test that omitted modules contribute no routes, dependencies, migrations or required settings.

## First production candidate

Use an existing-account email-code flow for the first slice. It avoids a password dependency while exercising delivery, durable state and revocation. Seed one local account. Public registration and recovery require separate opt-in designs. PostgreSQL is the first durable adapter. Keep its driver outside the default HTTP library.

| Proposed endpoint | Policy | Observable outcome |
| --- | --- | --- |
| POST /auth/email/request | Public, origin checked and throttled | Generic 202 for known and unknown addresses |
| POST /auth/email/verify | Public, origin checked and throttled | Consume once, issue a fresh cookie and return CSRF material |
| GET /auth/session | Guarded | Minimal subject, expiry and CSRF material, no-store |
| POST /auth/sign-out | Guarded, CSRF required | Commit revocation then expire cookie |

- Store identities under a unique method and canonical identifier. Bind challenges to purpose, recipient and expiry. Use a vetted random source, keyed code verification, bounded attempts and shared resend limits. Supersede prior codes on resend. Persist failed attempts even when verification fails. Keep delivery outside the database transaction with bounded retries and protected payloads.
- Lock and consume a valid challenge and create its session in one transaction. Concurrent submissions yield one session. Rollback leaves no partial success. Store only a digest of a high-entropy opaque session handle, subject reference, expiry, revocation state and CSRF binding. Check account status on resolution. Deny on store outage with a service fault. After revocation commits, the next lookup must fail.
- [Sessions](../../bloodline/security/session.blood) already signs actor, expiry and CSRF data. Preserve that API and its tests. Extract reusable cookie and CSRF policy where feasible. A signed actor alone cannot identify one revocable login. Use a separate cookie name for stored sessions. Require HTTPS, Secure, HttpOnly, explicit SameSite and configured origins in production. Reject unsafe cross-origin requests including sign-in. Never fall back to a weaker verifier after invalid credentials.
- Return 401 for missing or invalid sessions, 403 for policy denial and 429 for throttling. Keep auth responses uncached. Record bounded outcome codes, durations and request IDs. Exclude addresses, cookies, codes, tokens and request bodies from logs and traces. Verify redaction on failures.
- Run expiry cleanup in bounded batches. Document retention, key rotation, backup restore and session invalidation. A rollback disables the new mount and expires its cookie while preserving database state. Never silently restore a revoked login.

## Benchmark against Better Auth

Better Auth already supports [plugin endpoints, schema, hooks and client extensions](https://better-auth.com/docs/concepts/plugins), [server APIs](https://better-auth.com/docs/concepts/api), [database adapters](https://better-auth.com/docs/concepts/database) and [session caching](https://better-auth.com/docs/concepts/session-management). Use its [email OTP plugin](https://better-auth.com/docs/plugins/email-otp) with sign-up disabled. Candidate baseline is better-auth 1.7.32 from npm at planning time. Pin the exact package, lockfile, runtime, driver and configuration at execution. Verify behavior against that version.

### Developer effort and optionality

Build equivalent runnable examples from clean starters using documented APIs on each side. Keep both patches. Count hand-edited files and lines separately from generated output, required dependencies, schema objects, exposed routes, configuration keys and elapsed setup time. Repeat with a second implementer in reverse order. Record unsupported cases and custom glue. Do not count an unimplemented feature as a size win.

| Change from the working preset | Bloodline acceptance test |
| --- | --- |
| Replace mail delivery | Change one binding and its adapter. Same routes, schema and flow tests |
| Use an existing user directory | No duplicate user table or copied profile. Same protected handler |
| Keep only session verification | No sign-in routes, challenge tables or mail dependency in a clean install |
| Supply custom HTTP routes | Same service tests and browser protections. No default endpoints |
| Add tenant policy to one feature | No changes to authentication code or sibling routes |
| Add a second method later | Existing sessions and handlers continue unchanged |

Publish the matrix per task. Claim greater composability only for demonstrated differences. Also report Better Auth capabilities still missing, including broader provider and client support.

### Runtime protocol

Create an isolated bench/auth workspace following the [benchmark conventions](../../bench/README.md). Keep the TypeScript peer and lockfile outside shipped Blood packages. Use a Blood driver and thin shell entry point. Run the peer through its supported HTTP handler on a pinned Node runtime. Compare whole stacks. Record a bare JSON route on each as context.

1. Use the same host, CPU and memory budget, PostgreSQL version, pool limits, durability, network path, account cardinality and local delivery sink. Use separate freshly seeded databases. Start with 10,000 accounts and one active session each. Match expiry, refresh, rate limits, origin checks and revocation guarantees. Disable session caching on both for the primary run. Report mismatches separately.
2. Verify response semantics, cookies and persisted state before timing. Exercise session read, protected JSON read, code request through local delivery, verification with a fresh challenge, sign-out with a fresh session and the complete lifecycle. Prepare one-use fixtures outside timed single-operation runs. Include setup in lifecycle timing. Separate expected denials from successes.
3. Warm up 30 seconds, measure 60 seconds at 1, 16 and 64 concurrent clients, five paired repetitions alternating order. Use independent cookie jars and enough identities to avoid accidental throttling. Record actual throttles and errors. Add fixed arrival-rate runs at shared loads to expose queueing. Measure cold start separately.
4. Save raw histograms, successful operations/s, p50/p95/p99, error counts, CPU time per success, peak RSS, database calls and writes per operation. Publish paired medians and ranges, environment, commits, commands and sanitized configs in fresh output directories. Separate delivery acceptance from mailbox arrival. Never publish live session material.
5. Reject a comparison with failed correctness checks or unequal security semantics. Investigate any repeatable p95 regression above 10% at equal load before release. This is a proposed investigation threshold. No performance advantage is assumed.

## Delivery order and exit criteria

1. **Integration spike.** Compile a real stored-session guard and protected route under Blood 0.0.25. Demonstrate request-scoped database access, denied requests before parsing and no change to a starter without auth. Prove the equivalent Better Auth flow and freeze the shared behavior tests.
2. **Vertical slice.** Deliver PostgreSQL migrations, email-code service, browser adapter and example. Test expiry with an injected clock, concurrent consumption, rollback, restart, revocation, unavailable storage, wrong tenant and CSRF denial. Run the same adapter contract against a deterministic fake and PostgreSQL.
3. **Packaging.** Deliver CLI, doctor, route inspection, OpenAPI, client, example and upgrade guide. Exercise clean install, repeated init, removal and existing-app adoption. Review public allowlist and route snapshots. Run blood check, blood lint, blood test, release build, sh tests/verify.sh, sh tests/tools.sh and sh tests/native_only.sh serially. Use Blood Browser for the browser flow.
4. **Qualification.** Publish both benchmark matrices, review [security defaults](https://better-auth.com/docs/concepts/security) against the peer, complete independent security review and rehearse migration rollback. Block release on broken isolation, replay, credential disclosure or stale authorization.
5. **Expansion.** Add one OIDC provider to prove the second-method contract before generalizing it. Require explicit account linking. Then evaluate passkeys, password and recovery, MFA and machine credentials as independent modules. Keep organization policy in the application unless multiple real integrations justify a shared package.
