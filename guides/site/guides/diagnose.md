# Troubleshooting

Identify the running binary and reproduce the smallest failing request. Keep the status, time, route template and request ID. Redact identity material, raw payloads, database URLs and command keys before sharing logs.

## The CLI cannot generate a project

Run `blood --version` and `./bloodline-cli doctor` from the framework root. Use Blood 0.0.29 with its matching standard library and Clang 16 or newer. If package resolution fails, run `blood pkg fetch` in the affected workspace. Check the destination is unused. A partial generation is worth inspecting before choosing a fresh path.

For PostgreSQL profiles, run `blood pkg fetch` from the generated app. Confirm its lockfile pins the Borm commit in `borm.rev`.

## The server exits before listening

Read the field names in the startup error. For a generated API, unset `HP_PORT` to restore its default or choose a free port from 1 through 65535. An empty string still overrides the default. Run `doctor` with the same environment as the server. For a database app, check the URL scheme and host before investigating connectivity. See [startup configuration](configuration.md) for a reproducible failure with multiple fields.

## Health fails or the old handler still runs

Compare the port with the [starter matrix](contracts.md). Check startup output and the most recent rebuild result. A failed reload can leave the previous worker running. Stop the watcher, build the actual entry point, and launch the resulting binary directly. For database starters, inspect migration evidence, pool bounds and configured cache connectivity before retrying.

## A route returns an unexpected status

| Observation | First distinction | Next check |
|---|---|---|
| 403 on a valid preview | Default verifier or wrong resource | Compare network behavior with the [fixture](workshop.md) |
| 404 on a lookup | Missing route or missing row | Inspect the route template, then both tenant and ID |
| 409 on a command | Key reused for different intent | Compare original operation, resource, version and input |
| 412 on a command | Stale version or impossible transition | Re-read current state and confirm intent |
| 413 before the guard | Request exceeds the transport or route cap | Measure encoded bytes, including JSON or multipart overhead |
| 422 on a small request | Shape, content type or field validation | Remove unknown fields and compare types with OpenAPI |
| 429 | Admission quota | Slow the caller and check per-process limits |
| 503 on a lookup | Busy pool, timeout or dependency failure | Separate checkout wait from SQL time and cache connectivity |
| 503 outcome_unknown | Commit status unresolved | [Read the matching receipt](recovery.md) |

These meanings describe the example applications. Custom fault mappings can change the status and body.

## The schema looks right but a test fails

Inspect `routes --explain` in the generated application. Check that the running server and `application()` use the same mount. Review handwritten validation, test identities and stored fixture state. Diff against a baseline captured before the edit. Replaying generated write cases needs disposable data.

## A cached title is wrong

Repeat the lookup through the database-only configuration. If the database result is wrong, inspect tenant binding and fixture data. If only cached reads fail, check the environment prefix, tenant key, invalidation after commit and worker subscriptions. Stop serving affected cached data if it crosses a tenant boundary. Repeat the [isolation exercise](tenancy.md) before restoring caching.

## Report a reproducible problem

Include the framework commit, Blood version, starter command, minimal synthetic fixture, expected and observed response, and whether the failure uses an in-process client or a listener. Follow the [security guidance](https://skyvis-my.github.io/bloodline/security.html) for sensitive reports.
