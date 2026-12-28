# Testing API behavior across eleven applications

We used the same ten peers as the [development benchmark](../../../FEATURES.md). This is a selected cohort across three languages. It does not establish a popularity ranking. Each reference informed one [native Bloodline test](../../../bloodline/contract_tests.blood) or [sample test](../../../sample/tests.blood). The scenarios are our own. The peers run through a common HTTP client, independent of their test libraries.

| Testing reference | Behavior pinned in Bloodline |
|---|---|
| [Hono request tests](https://hono.dev/docs/guides/testing) | Denial keeps a single effective set of protective headers after conflicting hooks |
| [Elysia handler tests](https://elysiajs.com/patterns/unit-test) | Equal lower and upper bounds accept exactly one integer and reject incorrect shapes |
| [Express with Supertest](https://github.com/forwardemail/supertest) | A method mismatch advertises allowed methods while a missing path omits Allow |
| [Fastify injection](https://fastify.dev/docs/latest/Guides/Testing/) | Repeated query keys cannot replace valid or invalid path captures |
| [Koa middleware](https://koajs.com/) | Ordered response hooks remain specific to the selected method on a shared path |
| [Django test client](https://docs.djangoproject.com/en/5.2/topics/testing/tools/) | Member, anonymous and member requests receive independent identities |
| [FastAPI dependency overrides](https://fastapi.tiangolo.com/advanced/testing-dependencies/) | A nested failing backend restores the outer provider on exit |
| [Flask client requests](https://flask.palletsprojects.com/en/stable/testing/) | JSON accepts charset parameters and mixed case, rejects missing or incorrect media types |
| [Litestar test client](https://docs.litestar.dev/latest/usage/testing.html) | OpenAPI describes the bounded field, required path capture and distinct public and protected methods |
| [Starlette error responses](https://www.starlette.io/testclient/) | An application mapper returns a generic 503 with final header protection on backend failure |

## Additional shared HTTP coverage

The expanded [scenario list](contracts.py) adds two checks per testing reference above. These are original tests for the common orders fixture. Each pair runs on **every** application. The guide names indicate the inspiration for the pair, without claiming that the framework itself implements the fixture policy.

| Reference | First case | Second case |
|---|---|---|
| Hono | Project only declared read fields | Filter extra write fields |
| Elysia | Lower bound with metadata | Upper bound with metadata |
| Express | Missing text key | Successful read after miss |
| Fastify | Body quantity takes precedence | Query alone cannot supply a required body field |
| Koa | Denied guest read | Denied guest write |
| Django | Member write after guest | Anonymous write after member |
| FastAPI | Empty string validation | Boolean false validation |
| Flask | Formatted JSON | Invalid field with charset |
| Litestar | Missing required property | Omit nested metadata from output |
| Starlette | Missing record after write | Successful read after error |

## Loopback results

All eleven fixtures passed all 33 shared requests. These include role changes, query isolation, guard precedence over malformed JSON, recovery after denial, JSON shape and charset checks. Each requires a matching status, typed JSON value, JSON content type and one copy each of no-store and nosniff. The client reuses connections where supported. A server may close a connection between requests.

Four additional requests compare policies on the same applications. All four must match for Bloodline. Peer responses are observations because the original fixtures did not promise identical policies for these cases. The table shows status only. [The raw records](../../../security/peers/contracts.jsonl) also show JSON agreement, media type, Allow and protective headers. The 407 requests exclude the existing 19-case baseline and restart checks. This experiment leaves their timing boundaries unchanged.

| Fixture | text/plain | No Content-Type | DELETE on GET path | Unknown path |
|---|---:|---:|---:|---:|
| bloodline | 422 | 422 | 405 | 404 |
| elysia | 415 | 422 | 404 | 404 |
| express | 422 | 422 | 404 | 404 |
| fastify | 422 | 415 | 404 | 404 |
| hono | 201 | 201 | 404 | 404 |
| koa | 201 | 201 | 404 | 404 |
| django | 201 | 201 | 405 | 404 |
| fastapi | 422 | 422 | 405 | 404 |
| flask | 422 | 422 | 405 | 404 |
| litestar | 201 | 201 | 405 | 404 |
| starlette | 201 | 201 | 405 | 404 |

Five fixtures returned 201 for a valid JSON object sent with either text/plain or no media type. A 415 also rejects an unsupported type. A 404 for an unregistered method can reflect a routing choice. These are observations of the [fixture code](.), not security ratings of the underlying frameworks. The DELETE request targets an in-memory lookup route on loopback with no delete handler or persistent data.

## Reproduce

In the repository root run `blood test` or the complete gate `sh tests/verify.sh`. The gate runs all 37 live cases on Bloodline without requiring peer dependencies. It also validates the saved matrix using [four report tests](../../../tests/peer_report_test.py). The ten peer servers run only during an explicit full matrix run. For the full matrix follow the [dependency setup](README.md) and run from this directory with an unused output path.

```sh
../.venv/bin/python -O run.py new-contracts --contracts
../.venv/bin/python -O contract_report.py new-contracts
```

[Runner](contracts.py) · [Recorded environment](../../../security/peers/env.jsonl) · [Historical 17-case run](contracts-run/contracts.jsonl)
