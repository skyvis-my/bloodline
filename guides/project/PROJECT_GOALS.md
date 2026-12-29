# Bloodline project goals

A developer should be able to generate a native Blood API, add a protected
route and ship it with confidence about who can call it, what it changes and
how it behaves under load.

## How we judge the whole project

Use a fresh application as the end-to-end test. Generate it through the CLI,
build it outside the repository and exercise a protected operation over HTTP.
An authorized request must produce the expected result exactly once. Missing
credentials and insufficient permissions must disclose no protected data and
leave state unchanged. Making the handler public by mistake must fail the build.

Track three outcomes when comparing releases.

- **Safety and correctness.** Aim for zero unexpected public routes, unauthorized
  effects or unexplained contract changes. Any observed violation blocks a
  success claim, regardless of benchmark results.
- **Time to first protected route.** From a clean setup with prerequisites
  installed, record elapsed time, manual fixes and any undocumented steps to
  complete the exercise. Target zero workarounds and zero disabled protections.
- **Operating cost.** Compare successful requests per second, tail latency,
  errors, resident memory and time to first response on equivalent workloads.
  Report what improved and what became more expensive.

## What each subsystem must demonstrate

| Subsystem | Success criterion | Where to check |
| --- | --- | --- |
| HTTP and validation | Valid requests reach the intended handler. Invalid requests produce the documented response without running the write. Unrelated routes retain their behavior. | `blood test` and the [wire checks](../../CONTRIBUTING.md) |
| Routing and access control | Every public route is intentional. Guards and hooks match the reviewed inventory. A public group rejects a member-only handler at compile time. | `sh tests/verify.sh`, [routes](../../tests/routes.txt) and [public allowlist](../../tests/public-allowlist.txt) |
| CLI, starters and extensions | Generated projects build and test independently. Installed extensions preserve existing route protections. | `sh tests/tools.sh` and `sh tests/verify.sh` |
| Cache | Reads respect the selected consistency mode and expiry. Multiple workers invalidate entries within the documented guarantees. | `blood test` and `sh tests/runtime/redis_cache.sh` against the [cache contract](../CACHE.md) |
| Database profiles | Failed transactions leave no partial writes. Retries of an idempotent operation produce one committed effect. | Run the selected [profile checks](../../extensions/borm/README.md) and record the database and failure scenarios exercised. |
| Market commerce (experimental) | Checkout preserves order, payment and inventory invariants through retries. Customers can access only their own private records. | `sh examples/commerce/run.sh verify` and the relevant [shop scenarios](../../examples/commerce/README.md) |
| Telemetry | A request can be traced across logs and exported spans without exposing credentials or private payloads. | `sh bench/dx/check.sh` and review captured records for sensitive fields. |
| Guides and examples | A clean run of the documented steps produces the stated behavior. Generated pages and links pass validation. | Follow the changed example and run `blood run guides/site/build.blood && blood run guides/site/check.blood`. |

## Reporting progress

Record the revision, environment, scenario, expected result and observed result.
Separate automated checks from manual observations. Mark anything untested as
unverified. A passing core suite alone cannot qualify an optional subsystem.

For performance claims, follow the [benchmark guide](../../bench/README.md). Compare
the candidate with a named baseline on the same machine, with the same access
checks, payloads and concurrency. Keep raw runs and report ranges. If the
difference falls within run-to-run variation, call the result inconclusive.
