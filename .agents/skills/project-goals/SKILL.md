---
name: project-goals
description: Use /project-goals to measure Bloodline progress, select numeric acceptance criteria and rerun the relevant subsystem checks.
---

# Measure progress

Owner-approved primary metric — **8 of 8 subsystem checks
passing**. Count each row once. Missing, skipped, empty or failed checks earn
no credit. This measures regression coverage for the sampled behaviors.
Keep the [full protected-route journey and release checks](../../../guides/project/PROJECT_GOALS.md)
mandatory for release claims.

Baseline on 2026-12-29, dirty checkout at 469ce8b, Blood 0.0.25 — **7/8**.
Run serially from the repository root. Require exit zero as well as the target.
For suites count passed cases over selected cases and report cache hits.

| Area and metric | Target | Baseline | Command |
| --- | --- | --- | --- |
| HTTP strict validation cases passing | 100% | 12/12 | `blood test bloodline/validation/strict_tests.blood` |
| Route permit cases passing | 100% | 5/5 | `blood test bloodline/security/access_route_tests.blood` |
| CLI fixture failures | 0 | 0 | `blood run tests/cli/cli_test.blood` |
| Local cache cases passing | 100% | 9/9 | `blood test bloodline/extension_redis_cache_tiered_cache_tests.blood` in a fresh starter with `--with redis-cache` |
| Database profile boundary violations reported | 0 | 21 matching lines | `BORM_ROOT="$HOME/Projects/borm" sh extensions/borm/verify.sh --borm` |
| Market checkout input cases passing | 100% | 1/1 cached | `sh examples/commerce/run.sh blood test admin/cart/checkout_tests.blood` |
| Trace propagation cases passing | 100% | 12/12 | `blood test bloodline/observability/propagation_tests.blood` |
| Broken site references | 0 | 0 of 2,281 | `blood run guides/site/check.blood` |

Verified rerun on 2026-12-29 — **8/8**. Zero Borm boundary matches, all
starter checks passed, all 39 selected cases executed and passed, CLI passed
and 2,281 site references checked. The Borm check uses a local checkout
containing the pinned revision. It does not run live PostgreSQL transactions.

The original database verifier stopped at critical/postgres.in before starter tests.
Count matching lines separately from distinct defects. Check fresh site output
after guide changes. Rerun affected rows after each change and all rows before
claiming a new total. Preserve the baseline and report deltas. When a row is
already green, measure the proposed benefit separately with a workload-specific
number. Never lower a target to accommodate a failure.

## Lessons

The [commit exercise](../design-principles/SKILL.md) matched 3/5 predictions.
For the two misses, inspect `git show --stat 352f4ab` for the two removed
extensions and `git show -s --format=%s 9657051` for the adaptive catalog choice.
For future proposals measure retained dependencies and successful recovery
after saturation at each memory limit. The historical choices alone supply
no current runtime measurements.

Critical dependency experiment, 2026-12-29, dirty 2a3d2672, Blood 0.0.26,
Darwin arm64. Generate with `./bloodline-cli new DEST --with critical`.
After `blood pkg fetch`, compare `blood check && blood test critical && blood test hp`
before and after moving only `bloodline/extension_receipts*.blood` outside
a disposable copy. Both passed 46 + 1 cases with four then two extension
files. Removing weighted quota too failed compilation at both
[admission calls](../../../extensions/critical/service/admission.in#L75).
This tests generated source in isolation. CLI removal, live PostgreSQL and
other command presets remain outside this comparison.

### Restock experiment

2026-12-29, dirty f8542be9, Blood 0.0.26, Borm v0.2.0, PostgreSQL 19.0.
In disposable copies, use `sh examples/commerce/run.sh serve` with the
[seed](https://github.com/skyvis-my/bloodline/blob/1d06bebb/examples/commerce/storefront/sql/seed.sql). POST quantity 3
twice as admin to `/admin/products/tea/stock`, first without keys and then
twice with the same key. Read stock, critical.commands and critical.journal
after each request. The baseline unkeyed pair added 6 units and two journal
rows with zero receipts. Moving only STOCK to
`critical.policy(.Write,true,true,false,true)` returned 400 twice and added
zero units or rows. Both keyed pairs added 3 units, one receipt and one
journal row. Changed quantity under that key returned 409 and shopper attempts
returned 403 without writes. A fresh key added 3 more units.
`sh examples/commerce/run.sh blood test admin/route_contract_tests.blood`
passed 6/6 on baseline, 4/6 on the candidate and 6/6 after updating only the
[required key count and STOCK expectation](../../../examples/commerce/admin/route_contract_tests.blood#L691)
in the copy. This is a proposed contract change, outside the approved 8/8.

2026-12-30 — Extension rollout checks on Blood 0.0.26, Darwin arm64,
working tree during 2e25557d. The [extension suite](../../../tests/cli/extensions_test.blood)
passed with identical core and unused-extension release digests. Run
`blood run tests/cli/extensions_test.blood` to check automatic dependencies,
shared ownership, edited-file refusal and removal. Both
`sh extensions/borm/verify.sh --borm` and `sh extensions/borm/verify.sh --starters`
passed in isolated source copies. The latter exercised migration replay,
startup, health and default denial on disposable PostgreSQL for Borm,
cached Borm and Critical. The [Commerce runner](../../../examples/commerce/run.sh)
passed `verify` and all four `metrics` cases with the shared installer.

### Inventory and checkout trial

2026-12-30, working tree around 2e25557d, Blood 0.0.26, PostgreSQL 19.0,
Borm v0.2.0. Run `sh examples/commerce/run.sh prototype` for the
[paired trial](../../../examples/commerce/prototype/README.md). Baseline and
candidate each committed three orders after four outbox insert attempts,
including one injected failure, and sold the last mug once. Final tea stock
was 107 and 101 respectively. The six-unit difference came from rejecting
two unkeyed restocks in the candidate. Each profile retained two keyed stock
receipts. These are correctness observations on local fixtures.

### Runnable HTTP examples

2026-12-30, Blood 0.0.26, Darwin arm64. The original 18 test fixtures
provided zero example listeners. Run `sh tests/runtime/extension_examples.sh`
to verify [19 HTTP APIs](../../../examples/extensions/README.md) on loopback.
All 19 passed, including Core, 14 individual extensions, three packs and the
mixed upload example. The suite exercises the unavailable service branches.
Use the [PostgreSQL walkthrough](../../../examples/extensions/POSTGRES.md)
and a dedicated Redis instance to verify real persistence and cache hits.

### Commerce policy trial

2026-12-30, dirty b6b18e19, Blood 0.0.26. In a disposable copy, run
`sh examples/commerce/run.sh blood test admin/route_contract_tests.blood`
and repeat with `legacy` before `blood`. Baseline and typed constructors each
passed 6/6 per profile. Compare mode, admin, body, query and key_required
against a renamed copy of the original policy for each of the
[512 registrations](../../../examples/commerce/admin/route_contract_tests.blood#L22).
All matched. The 21 calls shrank from 1,095 to 731 bytes including trailing
commas and newlines, excluding indentation and match patterns. Helpers
increased the file by 24 lines. In the native profile, setting keyed=true
on the filtered admin read still passed 6/6 with the original helper.
Adding a third argument to read or exchanging Body and Admin on write
failed compilation. Giving STOCK the authenticated audience compiled and
failed 3/6 original tests. This trial covers declarations only.

### Commerce orchestration trial

2026-12-30, dirty 2b650b0c, Blood 0.0.26. In a copy, replace numeric patterns
from [policy](../../../examples/commerce/admin/policy.blood) with variants from
[binding](../../../examples/commerce/admin/operations.blood#L520) in a parallel
typed_policy function. Remove the fallback. Compare all five fields for each
ID with the original using `sh examples/commerce/run.sh blood test admin/typed.blood`
and the legacy equivalent. All 512 matched in each profile. Omitting Complete
failed compilation. Omitting COMPLETE from the original let all six route tests
execute and four failed. A separate `blood run` probe with a linear struct and
consuming finish rejected drop, double use, early return and unguarded failure
propagation. An errdefer consuming on failure and finish on success passed both
paths. No real lease, transaction or HTTP flow was exercised by that probe.

### Route admission

2026-12-30, working tree at b7e3090d, Blood 0.0.27, Darwin arm64.
A two-route probe with fixed limits [0, 1] moved the 503 from search to
reads when registration order changed. In the
[regression test](../../../bloodline/runtime/limits/route_concurrency_tests.blood),
hold the capped route's single slot with a global ceiling of two.
Both orders returned 503 on the capped operation and 200 on the other.
After release, denied and authorized requests returned 403 and 200.
Run `blood test bloodline/runtime/limits/route_concurrency_tests.blood`
(3/3) and `sh examples/collaboration/verify.sh` for live stream admission.
This measures correctness under saturation, without a throughput claim.

### Operation and stock checks

2026-12-30, Blood 0.0.27, baseline 3432d995 with the new
[Core assertions](../../../bloodline_core/work_tests.blood).
`blood test bloodline_core/work_tests.blood` passed 4/6 before and 6/6
after plan binding (one cached). Check both a foreign reviewer and a
different policy on the same numeric scope. Matching work must still settle.

On disposable PostgreSQL 19, run `psql -v ON_ERROR_STOP=1 -f native/checks/draft_stock.sql`
from the Commerce example against a seeded test database. The
[bundle case](../../../examples/commerce/native/checks/draft_stock.sql)
converted on the baseline. The candidate rejected it with 409, kept the
draft and left no reservations. Two complete bundles across two sites passed.
With a complete bundle at another site the initial check still returned 409.
The bounded search passed alternate shipment, split dispatch, shared stock
and cancellation in `sh examples/commerce/run.sh verify`. Search can return
409 after 8,192 steps.

Run `sh extensions/borm/verify.sh --workloads` for the
[HTTP cursor test](../../../tests/runtime/cursor_http.sh). Two pages returned
four distinct IDs with two event queries. The cross-tenant and malformed
cursors returned 422. Run `sh extensions/borm/verify.sh --starters` for the
[HTTP and worker replay](../../../tests/runtime/critical_http.sh). One write
produced one receipt, claim, audit record and outbox event. Revocation
denied both retries and status reads.

### Query and form limits

2026-12-31, Blood 0.0.28 on macOS arm64. Run
`BLOOD_NO_VERDICT_CACHE=1 blood test bloodline/validation/parameter_budget_tests.blood`.
All six cases passed. A 65-field contract request changed from 200 to 413
and 64 fields still returned 200. Refusing 65 strict fields dropped from
one heap allocation to zero in the decoder. The [review](../../../tests/security/README.md#query-and-form-parameter-review-20242026)
records the limits and three registered steps.

### JSON validation

2026-12-31, Blood 0.0.28 on macOS arm64. Run
`BLOOD_NO_VERDICT_CACHE=1 blood test bloodline/validation/json_boundary_tests.blood`.
The [seven cases](../../../bloodline/validation/json_boundary_tests.blood)
went from 0/7 to 7/7. They distinguish depths 16 and 17, preserve decimal
precision, and check that detailed validation hides unknown names.

### Trusted proxy

2026-12-31, Blood 0.0.28 on macOS arm64. Run
`blood run tools/security_regression.blood -- --group=pack`. The generated
starter passed all eight [proxy tests](../../../extensions/trusted-proxy/extension_proxy_tests.blood).
A missing client address on a trusted connection changed from 200 to 403.
A direct connection still ignores forwarded claims.

### Response policy

2026-12-31, Blood 0.0.28 on macOS arm64. The [release microbenchmark](../../../bench/dx/README.md#bloodline-microbenchmarks)
measured ten alternating pairs. A guarded writer with a trace header went
from 320 to 141 ns per call and from four allocations to one. Existing
policy conflicts stayed at three allocations. Run
`BLOOD_NO_VERDICT_CACHE=1 blood test bloodline/security/cookie_tests.blood`.
The one-allocation limit on finalization alone caught three allocations on
the original code. The suite went from 13/14 to 14/14 with the new test.

The next ten pairs used 13 cases on both builds. Policy conflicts fell
from 313 to 145 ns and from three allocations to two including the hook.
Finalization alone fell from two allocations to one (14/15 to 15/15).
Scanning every line took 191 ns for 32 headers in a trial. Keeping the HTTP
library lookup for larger blocks measured 48.8 ns against 48.1 ns before.

With the same 16-case fixture on both builds, a shared vector scan reduced
the 32-header case from 51.74 to 32.95 ns. All four 32-header cases improved
in ten of ten pairs with zero heap allocations. The cookie suite passed
16/16. Checking only the first candidate in each window failed the new
alignment test in a disposable build.

### Catalog dispatch

On macOS arm64 with Blood 0.0.28, ten alternating pairs of the
[dispatch benchmark](../../../bench/PERF_CLI.md#isolating-routing-and-dispatch)
measured 15.5–24.1% less dispatch time for role-vector guards. The
public GET was effectively unchanged (−0.1% median paired change).
Borrowing each guard result saved one allocation
and 64 bytes per verifier in this fixture. With the new test,
`BLOOD_NO_VERDICT_CACHE=1 blood test bloodline/routing/group_tests.blood`
passed 10/11 on the original runtime and 11/11 after the change. Measure
socket throughput separately with HTTP qualification.

### Public writers

2026-12-31 — On Blood 0.0.28, 12 alternating pairs of the
[comparison microbenchmark](../../../bench/comparison/README.md#isolate-dispatch-and-serialization)
against `2338018e` reduced median paired dispatch time by 9.3% for plaintext
and 9.0% for JSON. Including serialization reduced the gains to 2.2% and
0.9%. With the same server loop, paired socket throughput changed by
−0.6% and +2.2%. Report loop changes separately and compare the actual
headers as well as the bodies.
