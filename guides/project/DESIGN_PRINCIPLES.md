# Bloodline design principles

**The easiest way to use Bloodline should also be the secure way.** Apply this
rule to the HTTP library, CLI, starters, extensions, examples and documentation.
Judge a default by what happens when a developer copies the shortest example
and leaves every optional setting untouched.

## Secure by default

- **Deny by default.** Require an explicit decision to expose a route publicly.
  For protected operations, check permission for the requested action and resource.
- **Grant least privilege.** Give each handler only the data and capabilities it
  needs. Derive tenant scope from trusted context and enforce it at the data boundary.
- **Fail closed.** If a required policy is missing or a permission check cannot
  finish, stop before reading protected data or changing state. Reject invalid
  startup configuration before serving requests.
- **Make exceptions visible.** Scope any opt-out to the smallest affected operation.
  Name the protection it relaxes and document the consequences. Keep development
  shortcuts out of generated production defaults.
- **Use independent safeguards.** Bound request sizes and processing time, validate
  input at the boundary and enforce data integrity where writes occur.
- **Minimize disclosure.** Return only the fields the caller may see. Keep secrets,
  session tokens and private payloads out of errors, logs and traces.

### Check each decision as early as the facts allow

Trace a failure back to the first point where Bloodline could have prevented it.
For each input, ask four questions.

1. **Identity.** Do declaration, validation and use refer to the same value?
   Resolve names once under the rules of their source. Reject competing rules
   when the final route is registered.
2. **Authority.** Who may supply or receive the value? Check the peer and the
   permitted operation before trusting a claim or exposing protected data.
3. **Budget.** How much work can the value create? Bound bytes, counts and
   nesting before allocating or expanding input.
4. **Completion.** What survives an error? On failure, stop processing and
   discard partial output before anything can commit.

Keep the check in the shared framework path. Record the earliest decision and
its [regression case](../../tests/security/README.md#tracing-an-advisory) so
future changes exercise the same rule.

## Choose between designs

Protect security and data integrity first. If an existing default puts either
at risk, fix it even when compatibility, convenience or throughput suffers.
Explain the impact and provide a migration path that preserves the protection.

Among safe designs, choose the simplest one that meets the user's need. Keep
ownership and side effects clear. Preserve existing contracts where possible.
Introduce abstractions when concrete uses justify them and measure performance
on representative workloads before trading away simplicity.

## Verify the decision

Exercise the normal entry point with default settings. For a protected write,
show that an authorized caller succeeds, a caller outside the permitted scope
is denied, and an unavailable permission check leaves state unchanged. Check
what the caller sees as well as what was stored.

For example, adding a public health check should expose only that endpoint.
Review the [sample public route allowlist](../../tests/public-allowlist.txt) and
verify that a neighboring protected route still denies anonymous requests.
