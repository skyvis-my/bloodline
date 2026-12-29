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
[seed](../../../examples/commerce/storefront/sql/seed.sql). POST quantity 3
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
