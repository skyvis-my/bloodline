# Review mounted route policies

Run the CLI from the Bloodline checkout to inspect the sample API. Run it from
a generated workspace to inspect that application's routes.

```sh
bloodline-cli routes --policies > route-policies.txt
bloodline-cli routes --diff route-policies.txt
```

Commit the reviewed snapshot and run the second command in CI. It exits zero
when the snapshot matches, one when mounted policies drift, and three when
the snapshot or exporter is unavailable or incompatible. Drift output shows
removed and added rows in their registration order. Snapshot paths are
relative to the directory where you run the CLI.

Each row includes the method, path, owner, exposure, operation ID, effective
body limit in bytes, and app, feature and route check and hook counts. The
operational fields show the route concurrency limit (`unlimited` when unset),
the JSON-quoted audit label (`-` when unset), and whether conditional GET is
configured (`yes` or `no`). The snapshot covers the routes mounted by the
exporter's application constructor, including aliases. Use the wire tests
to check the behavior of guards, admission, audit delivery and conditional
requests.

New starters include the exporter. For an existing inventory entry point,
update the vendored Bloodline library, then return the application's
`policy_inventory()` when `std.os.args().contains("--policies")` is true.
Keep the usual `inventory()` call for compact and detailed output. Use
`routes --explain` separately to review the OpenAPI contract and access policy.

## Apply the declarations

A policy snapshot describes the mounted routes. Verify that the application
also installs the [admission layer](DEVELOPMENT.md) and the
[operation audit sink](OPERATIONS.md#operation-audit-events) it needs.
An unset per-route limit still shares the global ceiling. A declared audit
label alone does not emit records.

Try the [collaboration API](../examples/collaboration/README.md#verify) to see these policies together. Its tests hold both upload permits while a member lists posts. The listener check holds two event streams open and expects a third to receive 503. A stream needs its own permit because it can outlive the handler.

## Skip unchanged reads

For GET and HEAD, end a route chain with
`.conditional(current_version).handle(render)`. The framework runs the
guard, permit checks and declared input validation first. The version
callback receives the request and verified context. Check resource access
and existence there, including any permission that would otherwise run in
the renderer. A matching request can skip the renderer entirely.

Return `.Ok(.Some(bloodline.early_etag(scope, version)))` only when you can
identify the exact response. Include the tenant, resource, visibility,
query and encoding in the choice of scope whenever they affect the bytes.
Use a version from the same snapshot as the rendered body. If the renderer
reads a newer snapshot, set its ETag explicitly. Return `.Ok(.None)` to
continue without a validator when freshness is uncertain.

A matching If-None-Match returns an empty 304. A stale tag runs the
handler. Guarded responses retain the default no-store policy. For a
stateful backend, use `tag.not_modified(req)` and `tag.apply(mut reply)`
inside the authorized read, as in the
[collaboration example](../examples/collaboration/main.blood).
