# Follow a request through Bloodline

Trace `POST /projects/7/preview` in the [REST workshop](workshop.md). Use this path to decide where a change belongs and which failure should win when several inputs are wrong.

## Startup and dispatch

[api/main.blood](../../../tools/skills/bloodline/assets/starter/api/main.blood) builds the locked site. The `Live` layer implements `http.App`. Its `routes` method registers the site with the router and `handle` delegates requests to it. The `provide` block supplies the host, backend, application and observer. The separate `application()` entry point exposes the route model to tooling. Keep both paths on the same composition function.

A request can fail at the HTTP boundary before the feature runs. In particular, a payload above the route cap can produce 413 before authentication. A missing handler log alone tells you little about these requests.

## Identity and ownership

The guard returns a typed `Member` or a fault. The running REST example supplies `deny`. In tests, `fixture` produces a member of project 7. The ownership check reads the named capture through `bloodline.number` and compares it with the verified project ID.

A valid identity alone cannot authorize project 8. Keep this check in the route chain so every handler invocation has passed it. For multiple tenants, [scope the underlying query](tenancy.md) too.

## Validation and output

The handler calls `bloodline.json<Draft>` with the validator. A draft contains one string named `name`. Unknown properties are rejected. Blank names and names over 100 bytes fail validation. The successful handler returns the draft through `bloodline.ok`. Returning a dedicated response type keeps private persistence fields out of the response.

| Caller | Path ID | Body | Result | What it isolates |
|---|---|---|---|---|
| Default verifier | 7 | `{"name":"Example"}` | 403 | No identity |
| Test member 7 | 8 | `{}` | 403 | Ownership precedes decoding |
| Test member 7 | 7 | `{"name":" "}` | 422 | Domain validation |
| Test member 7 | 7 | `{"name":"A","extra":true}` | 422 | Closed object |
| Test member 7 | 7 | `{"name":"Example"}` | 200 | Response matches the draft |

## Where state enters

The preview has no store. A service route instead prepares a lookup from verified context and captures, then calls an injected backend. See the [project backend](../../../extensions/borm/starter/projects.in). The backend can distinguish no result from a busy database. For a write that must survive a lost response, follow [command recovery](recovery.md).

## Observe the result

Check the response status, body and headers in the [starter tests](../../../tools/skills/bloodline/assets/starter/api/tests.blood). In the running example, correlate a request using the returned `X-Request-Id`. Keep credentials, raw bodies and idempotency keys out of logs. See [telemetry](https://skyvis-my.github.io/bloodline/security.html) and [middleware](https://skyvis-my.github.io/bloodline/middleware.html) for response handling.
