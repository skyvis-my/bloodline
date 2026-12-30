# Bloodline guides

## Learn Bloodline

- [Run your first API](site/guides/start.md).
- [Add and test a protected route](site/guides/workshop.md).
- [Choose a deployment level](site/guides/levels.md).

## Build an API

| Task | Guide |
| --- | --- |
| Validate environment variables before listening | [Startup configuration](site/guides/configuration.md) |
| Generate a feature or reload a handler | [Development workflows](DX_WORKFLOWS.md) |
| Choose a starter or install optional capabilities | [Extensions and packs](../extensions/README.md) |
| Compose checks and response hooks | [Middleware](MIDDLEWARE.md) |
| Model commands, retries and ownership | [Business APIs](BUSINESS.md) and [authorization](AUTHORIZATION.md) |
| Handle forms, uploads, cookies and CSRF | [Files and sessions](FILES.md) |
| Configure local or Redis caching | [Application cache](CACHE.md) |

## Run and troubleshoot an API

| Task | Guide |
| --- | --- |
| Run or deploy the sample | [Operations](OPERATIONS.md) and [Kubernetes](../examples/kubernetes/README.md) |
| Inspect routes, contracts or service lifecycle | [CLI and contracts](DEVELOPMENT.md) |
| Compare mounted policies in CI | [Route policy snapshots](ROUTE_POLICIES.md) |
| Collect release evidence and review standards | [Assurance](ASSURANCE.md) |
| Review defaults, logs and traces | [Security](../SECURITY.md) |
| Investigate a failure | [Troubleshooting](site/guides/diagnose.md) |

## Work on Bloodline itself

- [Find code by task](../README.md#find-code-by-task).
- [Verify a change](../CONTRIBUTING.md).
- [Reproduce a benchmark](../bench/README.md) or [find earlier reports](../bench/reports/README.md).
