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
- Default statuses are TooLarge 413, Invalid and Field 422, Denied 403, Missing 404, Method 405 and Internal 500. Use `app.map_errors` for client-safe codes and selected field labels. Preserve Allow on 405.
- Feature hooks run in registration order after fault mapping, including on denials. Use `bloodline.header(mut res, name, value)` for replacement. Matched hooks do not run on router misses.

If the compiler reports an escaping view from a stored callback, inspect its signature and ownership boundary first. Keep borrowed contexts request-local. A mutable response writer can avoid the return-path clone. Do not weaken typed guards to satisfy a callback mismatch.
