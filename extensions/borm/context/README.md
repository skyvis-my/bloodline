# PostgreSQL tenant requests with local Borm

For a generated self-contained `Projects` service, see the
[local Borm project starter](project.md). Use `bloodline-cli new DEST
--with-borm` for the default-deny project lookup or `bloodline-cli new DEST
--with multi-tenant` for the [tenant extension](../../multi-tenant/README.md)
and isolation checks.

This opt-in adapter requires the Borm checkout that provides `borm.TenantDb`,
`borm.Pinned` and `borm.install_request`. The generated starter pinned to
v0.3.0 uses explicit tenant predicates. Its default verifier denies access.
Core and ordinary database applications need no tenant provider.

1. Use one matching Borm source for the application and runtime. See
   `tools/verify/bloodline/package.in` in Borm for dependencies and
   `tools/verify/bloodline/run` for a disposable local workspace.
2. Copy [adapter.in](adapter.in) and [savepoints.in](savepoints.in) into the application as `adapter.blood` and `savepoints.blood`
   and match the namespace. Implement
   `tenant_handler(command: str) -> http.Response needs { borm.TenantDb, borm.RequestMeta } fails { borm.Error }`.
   Use generated tenant models. Keep the pool and raw database outside this handler.
3. In a guarded feature, authenticate the caller and check workspace membership
   and action permissions. Build `VerifiedIdentity.from_verified` only from those
   results. The constructor validates fields and relies on your authentication.
   Construct `RequestContext.from_verified` with a request ID, optional span and
   optional absolute monotonic deadline. Keep verified claims separate from route input.
4. In the backend call `dispatch_tenant(ctx, policy, command)`. Supply a fixed
   `TenantPolicy` with the tenant column, allowed tables and optional deletion
   marker. Return `reply.response` and record `reply.events` and `reply.dropped`.
   A response outside 200–399 rolls back. Missing rows map to Missing, temporary
   database failures to 503 and other database errors to Internal.
5. Configure a restricted PostgreSQL role and enforce tenant isolation with
   USING and WITH CHECK policies on every listed table. See Borm's
   `tools/verify/bloodline/fixture` for the settings, audit trigger and role.
   Active RLS alone cannot validate a policy's meaning.

For background work, call `ctx.capture(operation)` and keep the resulting scope
with the job. Reauthorize the caller before `resume`. Supply the current identity,
same operation, new request ID and a fresh budget. A scope mismatch refuses
resumption. Apply separate authorization for individual resources.

Run `tools/verify/bloodline/run /path/to/bloodline` from Borm to exercise
the [adapter](adapter.in) and [runtime](../runtime/request_context.blood) through
guarded HTTP requests against a disposable PostgreSQL database.
