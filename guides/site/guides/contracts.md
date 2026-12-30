# Starter and CLI reference

Run the launcher from a Bloodline checkout. Save its absolute path before changing directories. Use fresh destinations. The examples below are alternatives.

```sh
cli="$PWD/bloodline-cli"
"$cli" doctor
"$cli" new ../hello --starter minimal
"$cli" new ../workshop --starter rest
"$cli" new ../office --with borm
"$cli" new ../managed --template managed
"$cli" new ../inventory --starter borm --with-cache --db postgres
"$cli" new ../ledger --pack critical-service
```

REST is the default. Use `--with critical` for the runtime or `--pack critical-service` for the command package. Both leave SQL files to the application. Run `sh examples/critical/setup.sh ../commands` for the [reference application](../../../examples/critical/README.md) with migrations. Use `--with NAME` for other individual extensions and repeat `--pack NAME` for combinations such as `uploads` and `response-optimization`. See the [catalog](../../../extensions/CATALOG.md).

## Add a durable command

From the generated office directory, create a model and a command with the same resource name.

```sh
blood pkg fetch --frozen
"$cli" add entity stock units:i64 frozen:bool label:str
"$cli" add slice warehouse/stock
"$cli" add command warehouse/stock reserve
"$cli" explain warehouse/stock
"$cli" verify warehouse/stock
```

Use `Stock.bind(ctx, plan)` with verified identity. Put policy, validation, the invariant and the decision in Blood. The command remains a preview until you call `repo.execute` from the rules. Use `repo.project` for authorized reads.

Configure the migration owner through `BORM_DB_URL` and the pinned CLI through `HP_BORM_CLI`. Review `migrate plan` before `migrate apply`. Use `migrate status --json` to inspect the ledger. Follow the [operation guide](../../../extensions/operations/README.md#make-a-decision-stateful) for grants, retry identity and recovery.

## Which service is running?

| Starter | Entry point | Default loopback port | Protected surface |
|---|---|---|---|
| Core minimal | `api.main` | 18487 | None |
| Core REST | `api.main` | 18486 | POST project preview |
| REST playground | `api.playground.main` | 18486 | Same verifier as REST |
| Managed | `api.main` | 18643 | Public status and lifecycle probes |
| Borm lookup | `hp.main` | 18526 | GET project by ID |

Set `HP_PORT` to override these defaults. See [startup configuration](configuration.md) for accepted values, typed settings and smoke checks. The standalone [extension examples](../../../examples/extensions/README.md) use `BLOODLINE_EXAMPLE_PORT` instead.

The repository sample uses `sample.main` on 18481. The Critical example and Borm lookup share a default port. Stop one or set `HP_PORT` before starting the other. In a database starter, run `blood pkg fetch` to install the pinned Borm packages. Database-free tests can run before configuring a server. See the [database starter guide](../../../extensions/borm/README.md) for migration setup.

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
