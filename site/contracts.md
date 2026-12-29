# Starter and CLI reference

Run the launcher from a Bloodline checkout. Save its absolute path before changing directories. Use fresh destinations. The examples below are alternatives.

```sh
cli="$PWD/bloodline-cli"
"$cli" doctor
"$cli" new ../hello --template minimal
"$cli" new ../workshop --template rest
"$cli" new ../inventory --profile high-pressure --db postgres
"$cli" new ../ledger --profile high-pressure --critical --db postgres
```

## Which service is running?

| Starter | Entry point | Default loopback port | Protected surface |
|---|---|---|---|
| Core minimal | `api.main` | 18487 | None |
| Core REST | `api.main` | 18486 | POST project preview |
| Enterprise | `hp.main` | 18526 | GET project by ID |
| Critical | `hp.main` | 18526 | State write and status. Add `--with-archive` for the archive pair. |

The repository sample uses `sample.main` on 18481. The two database examples share a default port. Stop one or set `HP_PORT` before starting the other. Both database generators need the [pinned Borm checkout](https://skyvis-my.github.io/bloodline/profiles.html). Database-free tests can run before configuring a server.

## Inspect a REST application

From the workshop directory, using the same shell as above, run the commands in order. Keep the baseline outside the generated application if it will be committed elsewhere.

```sh
"$cli" routes --explain
"$cli" inspect POST '/projects/{id}/preview'
"$cli" policy check --allowlist "$(dirname "$cli")/tests/starter-public.txt"
"$cli" openapi > before.json
```

The allowlist contains only `GET /health`. For a real application, store a reviewed list alongside the code. Investigate each unexpected public route before updating it. Inspect the verifier separately. An inventory cannot establish how an external identity provider behaves.

## Compare a candidate

After editing the application, run these checks from the same directory.

```sh
blood test api
"$cli" openapi diff before.json
"$cli" test --contracts --execute --boundaries
blood check
blood lint
blood build api.main --release -o server
```

| Check | Evidence | Remaining question |
|---|---|---|
| Inventory | Method, path, policy, owner and limits | Does the verifier identify the right user? |
| OpenAPI diff | Changes to described operations | Did handwritten behavior change? |
| Generated cases | Examples, malformed inputs and bounds | Are business invariants covered? |
| Release build | Entrypoint and service wiring compile | Can the binary start with its runtime dependencies? |

Omit `--execute` to inspect vectors. Execution can trigger writes. Use disposable storage and isolated identities. The starter uses an in-memory fixture for project 1. The handwritten ownership tests use project 7. Keep both fixtures aligned with their cases.

## Additional tools

Use [development workflows](https://skyvis-my.github.io/bloodline/workflow.html) for reload modes, [CLI and contracts](https://skyvis-my.github.io/bloodline/development.html) for route adapters and [the API explorer](https://skyvis-my.github.io/bloodline/explorer.html) to locate declarations. For a project with a different CLI revision, inspect its own generated inventory before comparing results.
