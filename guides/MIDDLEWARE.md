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
- `limit_body` takes bytes. The first explicit feature limit replaces the 65,536 byte default. Every later limit can only tighten it. The smallest applicable feature and route limit wins. An HTTP transport rejection can occur before any callbacks.
- Each `contract` adds requirements. A route accepts up to 64 contract arguments in total, including generated query and header arguments. Declare each source and name once. An empty contract preserves the existing rules.
- Give each request and response one schema. If `input`, `output` or a typed handler supplies a schema, omit that side from the explicit contract. Combine repeated JSON field constraints into a single definition, including inside optional objects and arrays. Duplicate names invalidate the entire shape.
- `validate` and `post_uint` require a JSON object containing exactly the named unsigned integer. Extra fields now return 422. For a known multi-field body, declare a `Shape`. Use `allow_unknown: true` on `UIntField` only when the route intentionally ignores extra fields.
- Put checks and caps before `validate`. The handler then takes a third `u64` argument. Without `validate` the handler receives only the request and context. Both return `Result<http.Response, bloodline.Fault>`.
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

Fault mappers must return a 4xx or 5xx response. Otherwise Bloodline uses its default response for that fault. A hook may customize an error within that range. If it tries to turn an error into a success or redirect, Bloodline discards the replacement body and headers and keeps the previous error status. Hooks still run in order. A response check cannot undo a database write. Authorize and validate before committing.

Unmatched paths and method misses use application response hooks only. For coverage beyond matched routes use an outer http.App layer. Pair offers its own optional public documentation path. Use explicit App mounts when a multi-feature application needs shared before or after callbacks.

[Scope tests](../bloodline/routing/chains/chain_tests.blood) · [Compiler rejection checks](../tests/verify.sh) · [Benchmark and raw data](../bench/dx/chains/README.md)
