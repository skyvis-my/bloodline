# API developer experience and features · 28 December 2026

This is an archived measurement. The [current comparison](../dx/features/CONTRACTS.md) uses ten JavaScript peers and a native Blood client.

This historical comparison used commit 895c2c2. See the [0.3 follow-up](ITERATION.md) for the current implementation.

**Bloodline was fastest to recheck an unchanged program and slowest to verify an edit.** Its three-route implementation took 47 nonblank lines. Elysia RC used 20, Hono 22 and the ten peers had a median of 25.5. The clearest opportunities for Bloodline are smaller application wiring, a faster edit loop and a generated API contract.

This is the same cohort as the [guarded GET comparison](DX.md), selected for continuity across Blood, JavaScript and Python. It is not a global popularity ranking. These are measures of code and tool behavior. No developers were timed or surveyed.

## What ran

Each implementation had to serve a public health check, a protected order lookup and a protected JSON create operation. All eleven passed the same 19 checks. The checks include role rejection before lookup or decoding, numeric type and range constraints, malformed input, declared output fields, stable JSON errors and two response headers. The role was simulated. No database or real authentication was involved.

After a baseline maximum of 10, the driver changed the maximum quantity five times per stack. Each pass checked both sides of the new boundary and whether 10 was still accepted. A second process then ran the same contract with unchanged files. That produced **55 timed edits, 55 unchanged controls and 2,508 successful HTTP contract checks** including baseline launches. The 12 additional OpenAPI reads were outside timing.

## Results

Times are milliseconds. **Total** includes writing the edit, a Blood dev build where needed, starting a fresh process, polling the health route and finishing the remaining checks. **Restart** is readiness on the unchanged launch. **Recheck** includes that restart plus the checks. Columns report independent medians and need not add up. The range covers the five edit totals.

| Stack | Lines | Bytes | Write + build | Start | Checks | Total | Range | Restart | Recheck |
|---|---:|---:|---:|---:|---:|---:|---:|
| Elysia RC | 20 | 905 | 0.1 | 36.7 | 9.6 | 46.0 | 45.6–70.3 | 35.0 | 45.0 |
| Hono | 22 | 841 | 0.2 | 51.4 | 7.8 | 59.4 | 51.4–83.9 | 46.9 | 54.9 |
| Koa | 35 | 1002 | 0.2 | 64.7 | 9.2 | 74.1 | 68.1–129.6 | 58.7 | 68.0 |
| Express | 25 | 934 | 0.2 | 64.8 | 10.8 | 74.6 | 68.4–88.7 | 57.4 | 67.0 |
| Fastify | 26 | 1078 | 0.1 | 83.4 | 8.3 | 92.5 | 88.2–111.6 | 84.2 | 93.0 |
| Flask | 24 | 894 | 0.1 | 117.8 | 8.0 | 126.7 | 116.8–145.7 | 136.2 | 144.5 |
| Starlette | 30 | 1358 | 0.3 | 140.4 | 7.3 | 148.2 | 137.2–159.3 | 135.0 | 142.4 |
| Django | 39 | 1527 | 0.3 | 159.9 | 9.3 | 169.8 | 161.0–178.0 | 153.0 | 161.3 |
| Litestar | 24 | 1202 | 0.1 | 202.2 | 7.3 | 209.9 | 192.0–234.3 | 211.7 | 217.3 |
| FastAPI | 32 | 1181 | 0.2 | 213.7 | 9.0 | 223.2 | 208.3–233.1 | 212.7 | 222.0 |
| Bloodline | 47 | 1966 | 285.4 | 104.7 | 4.3 | 393.3 | 390.3–434.3 | 5.5 | 9.7 |

Peer medians across ten stacks, excluding Bloodline, were 25.5 lines and 109.6 ms per edit.

Bloodline took about **3.6 times** the peer median for the full edit loop. Its post-readiness checks took 4.3 ms. The build and first launch accounted for nearly all elapsed time. An earlier exploratory run without the immediate restart control recorded 729 ms for Bloodline, so the exact magnitude varies. Neither run isolates the cause of the first-launch penalty. Runtime, compiler caches, OS scheduling and process creation are all part of this measurement.

## Feature comparison

The policy, validation and header columns describe code actually executed. **Live** means the harness retrieved an OpenAPI request schema and verified the edited maximum. All other schema and testing entries describe available approaches from the linked documentation. Plugins were not benchmarked. A blank capability in the fixture is not evidence that an ecosystem lacks it.

| Framework | Shared authorization | JSON validation | Headers | OpenAPI path | Focused testing |
|---|---|---|---|---|---|
| Bloodline at 895c2c2 | Typed feature guard | Derived Draft and domain validator | Framework defaults | Route inventory only in this API | [http.call_req](../../bloodline/tests.blood) |
| [Elysia RC](../dx/features/servers/elysia.mjs) | Request hook | TypeBox numeric constraints | Hook | [OpenAPI plugin](https://elysiajs.com/plugins/openapi) | [App handler](https://elysiajs.com/patterns/unit-test) |
| [Hono](../dx/features/servers/hono.mjs) | Path middleware | Manual predicate | Middleware | [Zod OpenAPI adapter](https://hono.dev/examples/zod-openapi) | [app.request](https://hono.dev/docs/guides/testing) |
| [Express](../dx/features/servers/express.mjs) | Prefix middleware | JSON parser and predicate | Middleware | [Annotated schemas](https://github.com/Surnet/swagger-jsdoc) | [Supertest](https://github.com/ladjs/supertest) |
| [Fastify](../dx/features/servers/fastify.mjs) | Scoped onRequest hook | [JSON Schema](https://fastify.dev/docs/latest/Reference/Validation-and-Serialization/) | Hook | [Swagger plugin](https://github.com/fastify/fastify-swagger) | [inject](https://fastify.dev/docs/latest/Guides/Testing/) |
| [Koa](../dx/features/servers/koa.mjs) | Router middleware | Node JSON reader and predicate | Middleware | External schema tooling | [Callback](https://koajs.com/) with [Supertest](https://github.com/ladjs/supertest) |
| [FastAPI](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/app_fastapi.py) | HTTP middleware | Strict Pydantic field | Middleware | [Live 3.1](https://fastapi.tiangolo.com/features/) | [TestClient](https://fastapi.tiangolo.com/tutorial/testing/) |
| [Litestar](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/app_litestar.py) | Shared before_request callback | Strict Pydantic plugin | Response helper arguments | [Live 3.1](https://docs.litestar.dev/latest/usage/openapi/index.html) | [TestClient](https://docs.litestar.dev/latest/usage/testing.html) |
| [Django](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/app_django.py) | Shared view decorator | JSON decoder and predicate | Response helper arguments | [Django REST Framework tooling](https://www.django-rest-framework.org/api-guide/schemas/) | [Django client](https://docs.djangoproject.com/en/6.0/topics/testing/tools/) |
| [Flask](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/app_flask.py) | before_request | get_json and predicate | Response tuples | [Flask-Smorest](https://flask-smorest.readthedocs.io/en/latest/) | [Flask client](https://flask.palletsprojects.com/en/stable/testing/) |
| [Starlette](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/app_starlette.py) | HTTP middleware | Request JSON and predicate | Response helper arguments | [Docstring schema generator](https://www.starlette.io/schemas/) | [TestClient](https://www.starlette.io/testclient/) |

### What made a difference

- **Validation semantics.** Initial Elysia integer and Litestar msgspec fixtures accepted the JSON string “1”. The passing versions use Elysia Number with a multiple-of-one constraint and Litestar's strict Pydantic configuration. Fastify disables coercion. This is a difference in the selected configurations, not a general property of the languages.
- **Policy placement.** The Bloodline app registered both protected routes on one typed feature and wrote no explicit header setters. Other fixtures set both headers themselves. Middleware and shared hooks also centralized that work effectively. The checks establish equivalent responses on this corpus, not a security ranking.
- **Schema drift.** [FastAPI and Litestar records](../dx/features/results/runs.jsonl) include the generated quantity definition after every edit. Bloodline's inventory can identify the owning feature and exposure. It cannot describe a field constraint inside an arbitrary validator. Explicit constraint metadata is needed for reliable documentation.
- **Observability.** The [separate logging experiment](DX.md) measured Bloodline's allowlisted access logging and sampled OTLP output. The present test made no peer telemetry comparison. It did not include authentication providers, persistence, hot reload or client generation.

## Priorities for Bloodline

1. Reduce repeated mount and dispatch code. Try a typed two-feature adapter against this fixture. Keep the negative guard compile test and target 30 or fewer nonblank lines without hiding policy in a shared benchmark helper.
2. Measure an in-process test loop and incremental builds separately. Target a sub-200 ms median edit-to-contract time on the same machine. Report cold launches separately.
3. Add declarative validation constraints and an OpenAPI export from the same metadata. Verify the maximum follows all five edits and document the 403, 404 and 422 envelopes. Do not infer executable validator semantics from field types.

## Reproduction and limits

[Commands and contract](../dx/features/README.md) · [Driver](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/run.py) · [Raw records](../dx/features/results/runs.jsonl) · [Environment](../dx/features/results/env.jsonl) · [Summary script](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/report.py)

Apple M4 Pro, macOS 27.3.1, Blood 0.0.23, Node 25.9.0, Bun 1.5.0 and Python 3.13.18. Versions are pinned in the [JS lock](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/package-lock.json) and [Python requirements](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/requirements.txt). Elysia is 2.0.0-rc.13. Python used Uvicorn and Flask used a WSGI adapter. Bloodline used its dev build. Nonblank lines and UTF-8 bytes include application code, imports and embedded listeners. They exclude dependency manifests, the shared driver and Python's external server command. Different formatting, static types and error-handling idioms influence size. The comparison measures these particular implementations on one shared machine.
