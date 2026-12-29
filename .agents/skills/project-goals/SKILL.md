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
