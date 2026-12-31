# Bloodline documentation

New to Bloodline? [Run your first API](start.md). If you already have a project, [find a task](#find-a-task) or [search the API explorer](https://skyvis-my.github.io/bloodline/explorer.html).

## Learn by building

1. [Install the toolchain and run the sample](start.md). Confirm the public and protected responses.
2. [Trace a project preview](workshop.md). Run a server, inspect the route, and add a boundary test without granting real callers access.
3. [Compare Core and Critical](levels.md). Choose by the state you need to preserve.
4. [Isolate database reads](tenancy.md) or [recover a lost command response](recovery.md). These are independent applications.

## Find a task

| I need to… | Start here | Check the result |
|---|---|---|
| Set a port or validate environment variables | [Startup configuration](configuration.md) | [Try an invalid value](configuration.md#load-a-typed-struct) |
| Add a route or a feature | [CLI workflow](https://skyvis-my.github.io/bloodline/workflow.html) | [Route inventory](contracts.md) |
| Wire a verifier and backend | [Routes and services](https://skyvis-my.github.io/bloodline/routing.html) | [Request lifecycle](lifecycle.md) |
| Apply checks to nested routes | [Middleware](https://skyvis-my.github.io/bloodline/middleware.html) | Test a protected child and a public sibling |
| Accept a form or session cookie | [Uploads and sessions](https://skyvis-my.github.io/bloodline/files.html) | Check limits, origin, expiry and CSRF |
| Share a decision between HTTP and a worker | [Business operations](../../../extensions/operations/README.md) | Compare both callers and check the stored result after retry |
| Page through tenant data | [Cursor lists and query budgets](../../../extensions/borm/WORKLOADS.md) | Continue across equal sort keys and reject a changed tenant |
| Keep reads available during uploads | [Collaboration API](../../../examples/collaboration/README.md) | Run the saturation and listener checks |
| Dispatch named actions | [Business APIs](https://skyvis-my.github.io/bloodline/business.html) | Check replay after a revision change |
| Add a persistent store | [Database profiles](https://skyvis-my.github.io/bloodline/profiles.html) | [Runbook](https://skyvis-my.github.io/bloodline/starter.html) |
| Select optional modules | [Extension catalog](../../../extensions/CATALOG.md) | `bloodline-cli extensions list` and `bloodline-cli packs list` |
| Cache project titles | [Cache](https://skyvis-my.github.io/bloodline/cache.html) | [Two-tenant exercise](tenancy.md) |
| Operate a service | [Reference app](https://skyvis-my.github.io/bloodline/operations.html) and [Kubernetes](https://skyvis-my.github.io/bloodline/kubernetes.html) | [Release checklist](release.md) |
| Diagnose an unexpected response | [Troubleshooting](diagnose.md) | [Security and telemetry](https://skyvis-my.github.io/bloodline/security.html) |

These guides cover Bloodline 0.5.0 on Blood 0.0.28. Generated applications contain a snapshot of the library. Check your copy before using a newer example.

## Look up an interface

Use the [API explorer](https://skyvis-my.github.io/bloodline/explorer.html) to search exported declarations. Use [CLI and contracts](https://skyvis-my.github.io/bloodline/development.html) for generated metadata, adapters and service lifecycle. The [starter matrix](contracts.md) maps commands to ports, packages and routes. The [Critical implementation](https://skyvis-my.github.io/bloodline/implementation.html) describes the transaction guarantees. Read [release gates](https://skyvis-my.github.io/bloodline/plan.html) separately from implemented behavior.

## Evaluate the framework

Start with the [HTTP workload](https://skyvis-my.github.io/bloodline/comparison.html), [integration measurements](https://skyvis-my.github.io/bloodline/results.html) or [catalog history](https://skyvis-my.github.io/bloodline/history.html). Compare only runs with matching hardware, payload, concurrency and connection reuse. A loopback JSON benchmark cannot predict a database transaction's tail latency.

## Documentation references

The organization follows [Django’s distinction between tutorials, topics and reference](https://docs.djangoproject.com/en/6.1/). The worked examples follow the progression in [FastAPI’s tutorial](https://fastapi.tiangolo.com/tutorial/) and the request checks in [Go’s Gin tutorial](https://go.dev/doc/tutorial/web-service-gin). Bloodline’s own starter code and tests define the behavior described here.

## Database verification

The [tenant isolation results](tenancy.md#verified-results) cover PostgreSQL tenant isolation and repeated Redis reads. The [Critical results](recovery.md#verified-results) include HTTP responses, SQL checks for duplicate writes and recovery after a failed delivery acknowledgement.

The live exercises used [Bloodline at daf6cd3](https://github.com/skyvis-my/bloodline/tree/daf6cd3), Blood 0.0.25 and [the pinned Borm revision](../../../extensions/borm/borm.rev). The follow-up starter suite passed for Critical and both Borm variants. Each applied its migrations, applied zero on a second pass, served health and denied an unauthenticated protected request. These checks used disposable local services and synthetic data.

The [framework CI run](https://github.com/skyvis-my/bloodline/actions/runs/52362297771) and [catalog qualification](https://github.com/skyvis-my/bloodline/actions/runs/52362297895) passed separately on [1bafd92](https://github.com/skyvis-my/bloodline/commit/1bafd92). The authenticated database exercises ran locally.
