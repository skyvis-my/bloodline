# Testing API behavior across eleven applications

Bloodline runs alongside Elysia, Express, Fastify, Hono, Koa, Polka, tinyhttp, itty-router, H3 and hapi. [Pinned versions](../package.json) and [runtime versions](../../../tests/security/peers/environment.txt) identify the cohort. The five [additional adapters](servers/peers.mjs) share validation, response construction and multipart handling. Their routers dispatch the requests. Results describe the fixtures and their configuration, not framework security rankings.

Each fixture passes a health probe and [17 baseline requests](baseline.jsonl). A separate [31-request sequence](scenarios.jsonl) requires 27 common outcomes including guard precedence, identity transitions, path and query isolation, JSON shape and response filtering. Each checks status, JSON value, media type, no-store and nosniff. Bloodline also enforces four routing and media policies. The other 40 policy observations are informational.

| Fixture | text/plain | No Content-Type | DELETE on GET path | Unknown path |
|---|---:|---:|---:|---:|
| bloodline | 422 | 422 | 405 | 404 |
| elysia | 415 | 422 | 404 | 404 |
| express | 422 | 422 | 404 | 404 |
| fastify | 422 | 415 | 404 | 404 |
| hono | 201 | 201 | 404 | 404 |
| koa | 201 | 201 | 404 | 404 |
| polka | 201 | 201 | 404 | 404 |
| tinyhttp | 201 | 201 | 404 | 404 |
| itty | 201 | 201 | 404 | 404 |
| h3 | 201 | 201 | 404 | 404 |
| hapi | 201 | 201 | 404 | 404 |

The [report](contracts.blood) checks completeness, duplicates and consistency with the scenarios. Bloodline also replays 27 OpenAPI-derived cases from the native contract generator. The original [response records](../../../tests/security/peers/legacy/contracts.jsonl) predate the cohort change.

[Run the comparison](README.md) · [Current observations](../../../tests/security/peers/contracts.jsonl) · [Generated outcomes](../../../tests/security/peers/generated.jsonl)

## Choosing shared cases

Keep each case tied to a distinct mistake. The baseline covers both quantity bounds, boolean rejection and output projection. The shared sequence adds extra fields before the declared field and nested metadata, a successful read after a missing record and a write after a role change. The [original testing references](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/CONTRACTS.md) identify the earlier frameworks that informed these checks.
