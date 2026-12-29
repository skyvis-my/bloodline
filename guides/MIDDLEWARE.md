# Route middleware

Start with the [generated project slice](../tools/skills/bloodline/assets/starter/api/projects.blood). Its application supplies the verifier and denies requests by default.

```blood
pub fn routes(guard: fn(http.Request) -> Result<Member, bloodline.Fault>) -> bloodline.Feature<Member> {
    bloodline.guard("/projects", guard)
        .post("/{id}/preview")
        .require(owns_project)
        .limit_body(4096)
        .handle(preview)
}
```

The verifier determines the context type. The owner defaults to the prefix with one leading slash removed. Use `guarded("projects", "/v1/projects", verify)` when the inventory name should differ. Use `public_group` only for intentional public access. A check on a public group receives Public and cannot create a verified Member.

## Register a chain

```blood
let orders = bloodline.guard("/orders", member)
    .get("/{id}").require(can_read).handle(read)
    .post("").require(can_create).limit_body(4096)
        .validate(bloodline.UIntField { name: "quantity", minimum: 1, maximum: 10 })
        .after(mark).handle(create)
    .delete("/{id}").require(admin).require(owns_order).handle(remove)
```

The second example shows application-supplied callbacks. A feature is consumed by `get`, `post`, `delete` or `route(.Patch, path)`. The pending chain is linear. Blood rejects discarding it before `handle` returns the completed feature. Keep chaining from that result or pass it to the mount. For an existing mutable feature the concise registration is still `orders.add(.Get, "/{id}", read)`. The two-argument `get` overload is not provided.

- `require` takes `fn(http.Request, C) -> Result<(), bloodline.Fault>`. Each check sees the same typed identity. The first error skips later checks, validation and the handler. Registration stores function pointers once.
- `limit_body` takes bytes. The smallest route limit and the feature limit win. The default feature limit is 65,536 bytes. An HTTP transport rejection can occur before any callbacks.
- `validate` currently accepts one UIntField. Put checks and caps before it. The handler then takes a third u64 argument. Without validate the handler receives only the request and context. Both return `Result<http.Response, bloodline.Fault>`. Use `bloodline.json` inside the handler for richer drafts.
- `after` receives a mutable response, including a mapped fault. It can change the response, so treat hooks as trusted code. Keep authorization decisions in checks. Use Observe or serve_async for effectful telemetry.

## Scope and order

| Stage | API | When |
|---|---|---|
| Application | App.before or Single.before | Matched requests within the body cap, before identity |
| Identity | guard or guarded | Once per selected guarded feature request |
| Feature | Feature.before | After identity and before route checks |
| Route | Chain.require | In registration order, then validation and handler |
| Response | Chain.after, Feature.after, App.after or Single.after | After mapping, from inner to outer, registration order within a scope |
| Final headers | Framework | Nosniff on application replies, no-store on errors and protected routes |

Application checks take the request alone and return the same result as require. Feature checks have the same signature as require. A route with checks receives protected caching even inside a public group. A sibling without checks stays public. The inventory reports per-scope counts on routes using middleware. OpenAPI marks checked routes as guarded without guessing authentication schemes.

Unmatched paths and method misses use application response hooks only. For coverage beyond matched routes use an outer http.App layer. Pair offers its own optional public documentation path. Use explicit App mounts when a multi-feature application needs shared before or after callbacks.

[Scope tests](../bloodline/routing/chains/chain_tests.blood) · [Compiler rejection checks](../tests/verify.sh) · [Benchmark and raw data](../bench/dx/chains/README.md)
