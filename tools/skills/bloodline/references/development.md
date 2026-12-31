# Route and service decisions

| Need | Use |
|---|---|
| Single guarded GET without identity data | `bloodline.guarded_get(path, guard, handler)` returns a Single. The guard returns `Result<bloodline.Public, bloodline.Fault>` via `bloodline.permit(decision)`. |
| Public endpoints | `bloodline.public_group(owner, prefix)` supplies `bloodline.Public`. |
| Shared authorization with typed identity | `bloodline.guarded<Member>(owner, prefix, guard)`. The guard returns `Result<Member, bloodline.Fault>`. Member must be cloneable. |
| Regular response | `feature.add(.Get, "/{id}", read)` with a noncapturing function borrowing request and context, returning `Result<http.Response, bloodline.Fault>`. |
| Large response | `feature.write` adds a third `mut http.Response` parameter. Assign it and return `.Ok(())`. Failure discards the partial response. Measure copies before changing a hot path. |
| Effectful work | `feature.service_route` prepares a key after guard success. Supply a layer implementing `bloodline.Backend.execute(key, req)`. The service receives the original request and key, not the typed context. Scope the key to the authorized resource. |

## Compose once at startup

Join prefix and suffix literally. Use an empty suffix for the prefix itself. Register callbacks before moving the feature into `app.mount`. Each returned `Mounted<C>` belongs with the app that assigned its route IDs. Preserve ownership when adding fields to the concrete application layer.

A single Feature<Public> can use `bloodline.single(move feature)` and `bloodline.Serve`. For multiple typed mounts follow [the starter](../assets/starter/api/main.blood). Register the App once into an empty builder. Dispatch by `matches(req)` and `run(app, req)`. Keep 404 and 405 handling through the app fallback. Provide the real Backend or `bloodline.Unconfigured` where service routes are absent. Unconfigured service calls return Internal.

## Inputs and faults

- `bloodline.param(req, "id")?` yields a raw UTF-8 string. `bloodline.number(req, "id")?` parses u64 and rejects overflow.
- `bloodline.json<Draft>(req, validate)?` requires application/json and a type deriving std.Json. The validator returns `Result<(), bloodline.Fault>`. Derived decoders may ignore extra keys. Map only declared fields to domain operations.
- For a strict body, use `bloodline.decode<T>(body, shape)`. On 0.4.1, build the shape with `bloodline.Shape.new().text_bytes("message", 1, 512)`. If your CLI advertises `--body-only`, generate all three with `bloodline-cli model --body-only --namespace api.orders --name Note --field message:text_bytes:1:512`. Review the output before saving it. Byte bounds apply after JSON decoding. A zero minimum permits an empty value. On CLIs with optional field support, allow omission with `message:text_bytes:0:512:optional`. Enforce media type and request size at the HTTP boundary.
- For an object you already parsed, use `bloodline.json_member_text`, `bloodline.json_uint` or `bloodline.json_count` with inclusive bounds. Preserve any exact-key checks. Test missing, unexpected and incorrectly typed fields.
- Use `bloodline.QuerySchema { allowed: ["q", "limit"], max_fields: 2 }.read(req)` for a bounded query. Declare repeatable fields explicitly. Use `.parse(raw)` when the input is already a string.
- Choose the ID rule by testing edge cases. All three helpers take the value and maximum byte length and accept lowercase ASCII letters, digits, hyphens and underscores. `bloodline.identifier_token` accepts any nonempty combination. `bloodline.identifier_part` also rejects a lone hyphen or underscore. `bloodline.identifier` requires a letter or digit first. Preserve a separate rule for case-sensitive IDs that allow uppercase.
- Default statuses are TooLarge 413, Invalid and Field 422, Denied 403, Missing 404, Method 405 and Internal 500. Use `app.map_errors` for client-safe codes and selected field labels. Preserve Allow on 405.
- Feature hooks run in registration order after fault mapping, including on denials. Use `bloodline.header(mut res, name, value)` for replacement. Matched hooks do not run on router misses.

If the compiler reports an escaping view from a stored callback, inspect its signature and ownership boundary first. Keep borrowed contexts request-local. A mutable response writer can avoid the return-path clone. Do not weaken typed guards to satisfy a callback mismatch.

## Application builders

For a single guarded feature use `bloodline.locked(move feature)` and the [starter layer](../assets/starter/api/main.blood). The builder refuses additional public routes at registration. For multiple contexts use `compose2`, `compose3` or `compose4` and an application layer calling `site.register(mut b)?` and `site.handle(req)`. Call `inventory()` or `openapi()` on these sites for offline inspection. Only the secure builder and locked starter enforce the public allowlist automatically.

For a strict JSON contract use `.contract(spec)` before `.handle` or `.write`. The [project example](../assets/starter/api/projects.blood) declares a closed request and response schema once. Use a typed guard and ownership check before validation. For an explicit public feature and a typed feature without automatic public allowlist checks use `bloodline.pair(bloodline.health(), move feature)` and delegate the concrete layer to `site.register(mut b)?` and `site.handle(req)`. See the generated starter. Keep explicit App mounts for more groups or custom mapping. Leave the public schema disabled unless its disclosure is intentional.

For one required bounded unsigned JSON field, register `feature.post_uint("", bloodline.UIntField { name: "quantity", minimum: 1, maximum: 10 }, create)`. The callback receives request, context and u64 after the guard succeeds. Use the numeric argument directly. Bounds are inclusive. Duplicate names and extra properties are rejected by default. Only set `allow_unknown: true` when the callback deliberately ignores other properties.

## Per-route checks

When the checkout exposes Chain, follow the starter's `guard(prefix, verifier).post(path).require(owns_project).limit_body(4096).handle(preview)`. Chain owns the feature until handle returns it. Continue directly with the next method or mount that result. Use add for simple mutation. Apply all checks before validate. Guard failure skips the handler, but response hooks run on mapped application faults. Do not use a hook to grant access. Test denied malformed input, sibling isolation, ordering, body caps and headers. The repository's guides/MIDDLEWARE.md describes the complete API.
