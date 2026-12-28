# Choose a level

Start with the guarantee your endpoint needs. These levels describe development workflows in the same experimental framework. They carry no production certification.

| Level | Example | State and recovery |
|---|---|---|
| [Core](../skills/bloodline-core/SKILL.md) | Preview a draft | In-process state resets on restart |
| [Enterprise](../skills/bloodline-enterprise/SKILL.md) | Read a tenant’s project | PostgreSQL with optional Redis caching |
| [Critical](../skills/bloodline-critical/SKILL.md) | Archive a project once | A durable receipt resolves retried commands |

## Install a Codex skill

From the Bloodline repository root, choose core, enterprise or critical. Copy the corresponding directory into your personal skills directory. This example skips an existing installation.

```sh
level=core
dest="${CODEX_HOME:-$HOME/.codex}/skills"
mkdir -p "$dest"
test -e "$dest/bloodline-$level" || cp -R "skills/bloodline-$level" "$dest/"
```

Start a new Codex session. Try one of these prompts.

- `$bloodline-core Add a protected preview endpoint and test wrong-owner denial.`
- `$bloodline-enterprise Verify tenant isolation with a warm project cache.`
- `$bloodline-critical Test an archive retry after a lost response.`

## Work through the documentation

Begin with the [quickstart](start.md), then [generate a feature](../guides/DX_WORKFLOWS.md) and [review its contracts](../guides/DEVELOPMENT.md). For persistent services, read the [profile overview](../high_pressure/README.md) and [database runbook](../high_pressure/starter/README.md). Review [operations](../guides/OPERATIONS.md), [security](../SECURITY.md) and [Kubernetes deployment](../deploy/kubernetes/README.md) before planning a rollout.
