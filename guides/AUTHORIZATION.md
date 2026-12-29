# Native authorization for Bloodline

Bloodline 0.0.25 supports typed requirements on features, routes, command sets and individual actions. See the [working approval example](../examples/sample/features/business.blood) and [local and stored grant test](../bloodline/security/access/access_policy_tests.blood).

## Permission tree and access levels

Application-defined access enums are the default. Each feature can supply its own enum or reuse one shared across the application. Bloodline imposes no fixed level names. A route requires a pair of typed values. The node names the capability. The level says how much access the caller needs there. The permission tree is independent of URL nesting, so aliases and commands use the same nodes.

```blood
@derive(Copy, Eq)
pub enum Sales { SalesRoot, Deals, Notes, Approvals, Customers }

@derive(Copy, Eq)
pub enum SalesAccess { View, Edit, Manage }
```

Define exhaustive node_key and level_key functions returning stable strings. Bind them to a decision function taking the verified Member and two stable keys. The following excerpt assumes the application provides those functions and handlers.

```blood
let policy = bloodline.AccessPolicy<Member, Sales, SalesAccess> {
    node: node_key, level: level_key, allows: allows }
let tree = policy.root(.SalesRoot)
policy.child(mut tree, .SalesRoot, .Deals)
policy.child(mut tree, .Deals, .Notes)
policy.child(mut tree, .Deals, .Approvals, true)
policy.child(mut tree, .SalesRoot, .Customers)
let levels = bloodline.AccessLevels.new()
policy.register_level(mut levels, .View)
policy.register_level(mut levels, .Edit)
policy.register_level(mut levels, .Manage)
policy.imply(mut levels, .Edit, .View)
policy.imply(mut levels, .Manage, .Edit)
```

Build the tables once and check tree.valid() and levels.valid() before serving. The application supplies them to the decision function through its verified context or service. Each declaration below is an independent example.

```blood
deals.get("/{id}").permit(policy.need(.Deals, .View)).write(read_deal)
deals.post("/{id}/notes").permit(policy.need(.Notes, .Edit)).write(add_note)
deals.commands("/{id}").require(owns)
    .revise_with("approve", move note, policy.need(.Approvals, .Edit), approve)
    .finish()
```

Use the same .permit call on a guarded feature or command set for shared requirements. All inherited requirements must pass. Each group evaluates its own checks against its own verified context. The command action gate runs after action selection and before payload validation or replay.

### How grants work

- Each registered level covers itself by default. The application explicitly declares any additional implications. In this example Manage covers Edit and transitively View. Independent levels can remain incomparable. Never rely on declaration order.
- At registration, reject duplicate level keys, unregistered references and implication cycles. Compute transitive coverage once. Local grants and database grants use the same table. Scope stable level keys to their catalog. Reject unknown database values without falling back to a default level. Keep approval, export and deletion separate when they are independent powers. Manage at Deals does not imply approval.
- A grant targets one node by default. A subtree grant also reaches descendants through ordinary edges, to any depth. A boundary starts a fresh inheritance scope. A grant directly on that boundary can cover its own descendants if explicitly marked subtree.
- For each requirement, accept any active grant in the tenant that covers both the node and the level. Never combine the level of one grant with the scope of another. A weaker direct grant does not reduce a broader grant. Use a boundary for an exception. No negative grants in v1.
- Validate unique stable IDs, one parent per non-root node, reachability and acyclicity at registration. Precompute eligible ancestors up to each boundary. Reject unregistered route nodes. Review newly inherited permissions in the CI catalog diff, including moves and removed boundaries.

### Same contract for local and database roles

Create `let grants = bloodline.AccessGrants.new()`. A local role can call `policy.grant(mut grants, .Deals, .View, true)` and `policy.grant(mut grants, .Notes, .Edit)`. A database provider loads equivalent rows for the verified actor's current tenant and active role IDs.

| Tenant | Role ID | Stable node ID | Level | Scope |
|---|---|---|---|---|
| t1 | reviewer | sales.deals | view | subtree |
| t1 | reviewer | sales.deals.notes | edit | exact |
| t1 | approver | sales.deals.approvals | edit | exact |

Resolve IDs through the catalog once per request. Keep IDs stable across display renames and require explicit migration for changed keys. Never infer ancestry by string prefix. Unknown values confer no access. A failed load prevents dispatch. Local roles can be enums and database roles can be tenant-defined IDs. Both providers return the same typed grants. Route code stays identical.

A reviewer can view deals and edit notes. They cannot edit deals, manage notes, view customers or approve. Adding the approver role allows the approval command only when ownership and any inherited checks also pass.

Load only rows for the authenticated subject and tenant through the application's database adapter. Append each with `grants.add(node, level, subtree)`. In the decision function return `ctx.grants.allows(ctx.tree, ctx.levels, node, level)`. The provider owns membership freshness and must propagate load failures through the verifier. The framework stores stable keys in rules and checks grants one row at a time. Use distinct stable keys for distinct enum variants. The compiler checks enum types but cannot prove key mappings are unique.

## Why combine the models?

- [RBAC](https://csrc.nist.gov/projects/role-based-access-control) groups permissions into roles. Use tenant-scoped roles for job responsibilities. Avoid creating a role per deal.
- [ReBAC](https://openfga.dev/docs/concepts) expresses ownership, sharing and group membership. Start with typed relationship lookups. An application with inherited sharing can supply an OpenFGA adapter behind the same interface.
- [ABAC](https://csrc.nist.gov/pubs/sp/800/162/upd2/final) evaluates attributes of the caller, object and environment. Use named, typed predicates for rules like approval limits. Keep expressions and database queries in application code.

For v1, union grants from active roles in the selected tenant, then require every listed constraint. An owner still needs the grant. If sharing should independently grant access, add an explicit, reviewed alternative in a later schema. Avoid implicit OR semantics. Follow [OWASP guidance](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html) on default denial and checking every request. Borrow the principal, action, resource and context structure from [Cedar](https://docs.cedarpolicy.com/auth/authorization.html). Keep the default evaluator local. A future external evaluator must meet the same failure and latency contract.

## Further design goals (not implemented)

1. **Compile once.** Extend the route metadata in [main](../bloodline/main.blood) and command metadata in [commands](../bloodline/commands/commands.blood). At registration, freeze typed declarations on routes and operations, including inherited middleware checks. Preserve canonical identity through [alias expansion](../bloodline/validation/aliases.blood). Share one policy compiler between CLI and runtime. No file reads, expression parsing or route scans per request.
2. **Identify once.** Reuse [Identity](../bloodline/security/identity.blood) to verify the subject and select an active tenant from trusted membership. Project the resulting context into actor, tenant and scoped grants. For JWTs, pin allowed algorithms, verify signature, issuer, audience, token purpose and time bounds before mapping claims per [RFC 8725](https://datatracker.ietf.org/doc/html/rfc8725). Never accept raw role headers. For immediate revocation, consult current membership or a grant version on sensitive writes. Token-only roles remain stale until expiry.
3. **Enforce before work.** In dispatch_table, after the effective verifier and before contract parsing, check the route grant first. Resolve the typed capture and fetch only authorized tenant data. Check ownership before processing the body. Preserve inherited checks and .require as additional restrictions. In run_command, select the bounded envelope action, enforce its permission and existing permit before data validation, replay or mutation. Conditions needing body values run after typed validation and before any effect. Initially allow only conditions on trusted context and stored facts.
4. **Carry scope to storage.** Give the handler an authorized resource or scoped repository. For lists, apply the scope in the query before counts and pagination. For writes, bind tenant, object and checked revision to the conditional update, rechecking mutable facts atomically. A stale decision must never authorize a changed record. Reauthorize retries before returning replayed data. Background consumers must reestablish scope at execution.
5. **Fail closed.** Preserve existing fault mappings during migration, including the sample's 403. Treat missing grants as denial and provider outages as unavailable. Do not fall back to guest or an earlier allow. Record policy version, operation, outcome, bounded reason code and latency internally. Keep tokens and resource details out of metrics and public faults.

## Future rollout and verification

Start with an opt-in strict application builder. Keep existing builders compatible. Extend routes --explain and inspect to show canonical route, aliases, grant, resource and action requirements. Make policy check flag missing declarations and compare the generated inventory with a reviewed snapshot in CI. Emit permission names as optional OpenAPI metadata without publishing membership or internal predicates.

Pilot the sample with an adapter mapping synthetic actor 42 to approver and deal 7 to owner. Keep the original callbacks until parity is demonstrated. Move the actor rule into membership and the owns check into the resolver, then add a command overload that requires a compiled action binding in place of the old permit callback. Introduce approval limits separately. Cover static and dynamic dispatch. Explicitly exclude separate streaming listeners until wired and tested.

Extend the [wire suite](../tests/integration/business.blood) with focused cases.

| Case | Mistake it catches |
|---|---|
| Custom levels in shuffled declaration order, including an independent level | Accidental ordinal comparison or implicit highest privilege |
| Manage covers View through Edit, reverse fails | Missing or reversed transitive coverage |
| Run the reviewer example against both providers | Local and database grants diverge |
| Deals Manage subtree versus Approvals View | Inheritance crosses a boundary |
| Deals View subtree plus Notes Edit exact versus Deals Edit | Level leaks between grants |
| Deep descendant, sibling and same-prefix unrelated node | Incorrect ancestor resolution |
| Missing declaration, newly added action or unknown callback | Registration silently defaults to allow |
| Owner with member role and malformed action data | Action validation runs before permission |
| Approver with wrong owner on either alias | Alias or role bypasses ownership |
| Same actor and numeric ID in two tenants | Resolver or request cache omits tenant |
| Limit equal to amount, then one unit below | Incorrect comparison boundary |
| Membership revoked after success, same replay key | Replay bypasses fresh authorization |
| Ownership changes between lookup and commit | Conditional write uses stale authority |
| Resolver timeout | Provider failure becomes a grant |
| Public sibling and guarded static route | Policy leaks across routes or dispatch modes |

For every rejected write assert unchanged revision, no new replay entry and zero emitted effects. Benchmark the existing callback against equivalent compiled RBAC, then add ownership and limit checks separately. Measure throughput, p50/p99, allocations and resolver calls on allow and deny paths. Require zero provider calls for a missing grant and at most one resource fetch per request for the example. Keep decision reuse request-local. Report measured overhead before choosing a latency budget.
