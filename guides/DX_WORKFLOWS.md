# From an empty directory to a checked API

Use the Bloodline checkout's launcher from your application directory. The examples use Blood 0.0.25 with its matching standard library and Clang 16 or newer. The CLI finds the enclosing workspace.

```sh
cli="$PWD/bloodline-cli"
"$cli" doctor
"$cli" new ../orders-api --template rest
cd ../orders-api
"$cli" dev --fast --once
```

Choose `minimal` for a health endpoint, `rest` for the protected project example, or `managed` for service lifecycle management. The following examples use the REST starter. Its running server rejects protected requests until you connect a verifier.

## Check a change

Use `dev --fast` while editing. It runs focused tests before diagnostics and reports stage timings. For a tests-only pass, add `--no-lint --no-check`. Use `dev --reload` in a separate terminal to rebuild and restart the application after edits. A failed build leaves the last successfully built worker running. A successful process launch does not guarantee readiness. Check `curl -i http://127.0.0.1:18486/health` to confirm the listener is ready. Run the full test suite before shipping.

```sh
"$cli" check --strict --json
"$cli" policy check --allowlist /path/to/reviewed-public-routes.txt
"$cli" routes --explain
"$cli" test --contracts --execute --boundaries
```

The starter runs generated cases in memory with verdict caching disabled. Its test-only verifier grants access to project 1, matching the generated path example. Denial cases use the rejecting verifier. Adapt the fixture in `api/tests.blood` when your ownership model or required business state changes. The test checks expected statuses, declared response headers and known error bodies. Generated success cases can invoke write handlers. Use isolated test storage.

Supply an explicit `--base http://127.0.0.1:PORT` only for a disposable running test server. This switches to real HTTP requests. The default starter denies protected requests, so credentialed cases require a configured verifier and matching fixtures. Omit `--execute` to export the vectors without replay.

## Reload a handler in a resident process

The experimental macOS demo keeps the HTTP listener, guard and POST route running while you edit the GET handler. Run from the framework checkout with Blood 0.0.25 and Clang installed. Choose an unused workspace path.

```sh
cli="$PWD/bloodline-cli"
sh bench/dx/features/resident/new.sh /tmp/bloodline-resident
cd /tmp/bloodline-resident
"$cli" dev --reload --resident
```

Edit the body of `read` in `api/live.blood`, then run `curl -H 'X-Demo-Role: member' http://127.0.0.1:18487/orders/42` in another terminal. The watcher uses LLVM to build a new dynamic library. The first authenticated read loads it. Compilation errors leave the last working generation available.

This mode is for trusted local code using the demo's fixed `bl_call` interface and shared Blood runtime. Keep the exported wrapper and request and result types unchanged. Restart after editing host inputs or after 128 generations. Loaded images stay mapped so concurrent requests and returned strings remain valid. Use the ordinary watcher for other applications and for edits to shared types.

### Reload only the lookup logic

Pass `--logic` to both `new.sh` and `dev --reload` in the example above, using a fresh directory. Edit `lookup` in `logic/read/live.blood`. The host extracts a string ID, calls the isolated Blood package and turns the optional order ID into JSON or a missing-order error. The package can change parsing, branching and computation. Use `--resident` for access to the complete request and response. Both modes support the same recovery and restart rules.

## Reload numeric edits

Run `"$cli" dev --reload --hot` to opt into faster saves in a local development workspace. The first build creates a temporary copy of the application. The watcher supplies supported unsigned integers to that copy through reserved `BLOODLINE_DEV_SLOT_*` environment variables. Changing only those values restarts the compiled executable with the new numbers. Your source files and release build stay unchanged.

Inside a top-level `pub fn main()` the watcher recognizes these single-line forms with plain decimal literals.

```blood
let ceiling: u64 = 10
orders.post_uint("", bloodline.UIntField { name: "quantity", minimum: 1, maximum: 10 }, create)
```

It also handles a chain line such as `.limit_body(4096)`. Keep the opening brace on the function declaration line. A different expression, a change to handler logic, or an edit in a helper such as the starter's `projects.routes` requires compilation. On a failed build, the existing worker stays active. A restart resets process-local state. Run the ordinary build and tests before shipping.

When you change handler logic, the hot watcher now keeps its temporary workspace across native builds so Blood can reuse incremental compiler state. It writes only changed application files when the file list and dependencies stay the same. Renaming a file or editing a dependency refreshes the entire copy. The watcher removes the copy on normal shutdown. [Handler and cold build measurements](../bench/dx/features/EDITS.md#native-handler-changes-and-cold-builds) cover the full path to a verified HTTP response.

## Measure edit feedback

Run `"$cli" feedback ../feedback-results --rounds 5` with a new output directory. This benchmark edits a temporary reference application and its focused test. It records check and test times separately in `feedback.jsonl` and `summary.json`. It excludes worker launch and HTTP readiness. Use the [source edit benchmark](../bench/dx/features/EDITS.md) to include those costs.

## Inspect a request

```sh
"$cli" inspect POST /projects/7/preview --trace --fixture owner --body '{"name":"Example"}'
"$cli" inspect POST /projects/8/preview --trace --fixture owner --body '{}'
"$cli" inspect POST /projects/7/preview --trace --fixture anonymous
```

The first request returns 200. The second returns 403 because the test member owns project 7. The anonymous fixture also returns 403. Inspection displays the matched route, declared checks and limits, then executes one request inside the REST starter test layer. The status explanation is inferred from the response. It cannot identify which custom middleware returned a particular status. Run it only with isolated application dependencies.

For detailed JSON errors, add `.detailed_validation()` to a route with an input contract, before `.handle(...)`. The default response stays generic. Opted-in failures include bounded `issues` with a schema path and stable code. Undeclared keys are redacted. In a test use `reply.expect_issue("name", "too_long")`. For offline checks use `shape.issues(raw)`.

## Add a protected resource

```sh
"$cli" add resource orders --field quantity:uint:1:100 --field product:text:1:120 --guard member --dry-run
"$cli" add resource orders --field quantity:uint:1:100 --field product:text:1:120 --guard member
"$cli" routes
blood test api
```

Review the generated storage implementation before connecting a database. The sample data is for exercising handlers and ownership checks.

## Generate a typed request

```sh
"$cli" model --namespace api.notes --name CreateNote \
  --field text:text:1:80 --path id --query 'tag?' --header X-Trace:trace
```

Review the emitted source before saving it under `api/`. The shape, slot bindings and route adapter come from the same declarations. The path, query and header values arrive as strings. Use a distinct destination field for each wire source. Regeneration replaces custom handler code if you redirect over a modified file.

## Share the API with clients

```sh
"$cli" client generate --lang typescript --out orders.ts
"$cli" client generate --lang blood --out orders.blood
"$cli" client check --lang typescript --out orders.ts
```

The Blood SDK builds requests and decodes responses. Supply your own HTTP transport. The TypeScript SDK uses fetch. Generation reads the workspace's offline OpenAPI entry point. Commit the generated file alongside its contract and run the check in CI. It exits unsuccessfully if the file is missing or differs from freshly generated output. Review operations with missing schemas before relying on the generated types.

## Explore a local contract

In one terminal run `blood run api.playground.main` in the REST workspace. This development entry allows the explorer origin and keeps the normal application verifier. In another terminal run `"$cli" dev --playground` and open `http://127.0.0.1:18488/`. The default target is `http://127.0.0.1:18486`. The explorer loads a snapshot of the contract. Restart it after a schema change. Use a disposable service for requests that change state.
