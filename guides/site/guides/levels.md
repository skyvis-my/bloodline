# Choose a level

Start with the guarantee your endpoint needs. These levels describe development workflows in the same experimental framework. They carry no production certification.

| Level | Example | State and recovery |
|---|---|---|
| [Core](../../../tools/skills/bloodline-core/SKILL.md) | Preview a draft | In-process state resets on restart |
| [Critical](../../../tools/skills/bloodline-critical/SKILL.md) | Archive a project once | A durable receipt resolves retried commands |

Core supports optional [PostgreSQL reads and Redis caching](tenancy.md).

## Install a Codex skill

From the Bloodline repository root, choose core or critical. Copy the corresponding directory into your personal skills directory. This example skips an existing installation.

```sh
level=core
dest="${CODEX_HOME:-$HOME/.codex}/skills"
mkdir -p "$dest"
test -e "$dest/bloodline-$level" || cp -R "tools/skills/bloodline-$level" "$dest/"
```

Start a new Codex session. Try one of these prompts.

- `$bloodline-core Add a protected preview endpoint and test wrong-owner denial.`
- `$bloodline-critical Test an archive retry after a lost response.`

## Work through the documentation

Begin with the [quickstart](start.md), then [generate a feature](../../DX_WORKFLOWS.md) and [review its contracts](../../DEVELOPMENT.md). For persistent services, read the [Borm starter guide](../../../extensions/borm/README.md) and [Borm runbook](../../../extensions/borm/starter/README.md). Review [operations](../../OPERATIONS.md), [security](../../../SECURITY.md) and [Kubernetes deployment](../../../examples/kubernetes/README.md) before planning a rollout.
