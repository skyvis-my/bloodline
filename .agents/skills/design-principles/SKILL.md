---
name: design-principles
description: Use /design-principles to choose between Bloodline designs, explain a trade-off or revisit a recurring decision using repository history.
---

# Choose a design

Apply the [existing principles](../../../guides/project/DESIGN_PRINCIPLES.md) first. Secure
defaults are already required. The five historical interpretations below
are approved by the owner. Cite the relevant choice,
explain the rejected alternative and say what evidence would change the pick.

1. **Require explicit access.** Keep permission checks ahead of protected work.
   4c48a11 “Require explicit exposure” and ef3d4ae “Exercise API authorization policies”.
2. **Keep optional capabilities out of the default path.** Require evidence of
   general need before expanding it. a1d2127 “Make six Bloodline add-ons opt-in”
   and 3257f2c “opt-in telemetry”.
3. **Keep developer workflows native.** Prefer Blood for reusable tools and
   keep wrappers thin. 9d06733 “Restore native-only CI with Blood verification tools”
   and d7ad762 “Port Bloodline tooling and test clients to Blood”.
4. **Bound work by available resources.** Prefer explicit limits and recovery
   over uncontrolled admission. 317b5bb “Size Bloodline listeners from Linux
   memory and descriptor limits” and 4fc0c3e “Adapt live socket admission”.
5. **Require comparable evidence.** Match workloads and retain raw results
   before recommending an optimization. d29ee51 “paired keep-alive and
   fresh-socket trials” and 36b1ebe “raw measurements”.

On refresh, inspect up to 100 recent commits and relevant PR reviews in
skyvis-my/bloodline. Check actual diffs for exceptions. Distinguish inferred
preferences from explicit approvals. Ask before adopting revisions. Use the
[blind evaluation](../empirical-research/SKILL.md) before independent decisions.

## Lessons

Commit practice, 2026-12-29 — 3/5 with a fresh evaluator given summarized
rules. Scoped replay (842b244), bounded subscription lag (b999ab0) and the
Blood benchmark harness (d7ad762) matched. Two proposed refinements follow.

- Opt-in status alone does not justify retaining a feature. Check whether
  it still belongs in this framework. The evaluator chose retention where
  352f4ab removed approval and state-transition extensions.
- Fix the benchmark environment while allowing production limits to adapt.
  The evaluator chose fixed connections where 9657051 scaled to memory.

Only four PRs were available and none had formal reviews. These examples
are now visible and ineligible for future blind evaluation.

Advisory observation, 2026-12-29. Check dependencies per generated application.
[Critical command receipts](../../../extensions/critical/README.md) belong to
the transaction. [Webhooks](../../../extensions/webhooks/extension_webhooks.blood)
call the HTTP receipt helper. A shared term alone does not justify installing
both implementations. See the [removal experiment](../project-goals/SKILL.md#lessons).

Advisory observation, 2026-12-29. For an additive command such as
[restock](../../../examples/commerce/admin/admin/admin.blood#L27), require a
stable intent key in a new API when the same delivery may be retried. A journal
records both unkeyed attempts. A new key still permits another delivery.
Review compatibility before changing an existing optional key. See the
[restock experiment](../project-goals/SKILL.md#restock-experiment).

2026-12-30 — [Selection and ownership](../../../extensions/README.md).
Applications select extensions or packs. Resolve mandatory dependencies
without mounting routes, granting access or executing migrations. Preserve
independent owners on removal. The standalone Critical runtime and command
service export different APIs under the same package name, so reject a
combined selection before changing the workspace. See the
[profile checks](../../../extensions/borm/verify_starters.sh).

Advisory follow-up, 2026-12-30. When comparing commerce adapters, keep the
same Critical coordinator, HTTP identity checks, database grants and stock
fixtures. Test rollback at the [outbox insert](https://github.com/skyvis-my/bloodline/blob/1d06bebb/examples/commerce/prototype/sql/fault.sql)
before retrying the original command. A replay response alone cannot show
whether inventory was restored. See the [paired trial](../project-goals/SKILL.md#inventory-and-checkout-trial).

Owner correction, 2026-12-30. A minimal API example must start a real HTTP
server and show a request someone can send. Keep the handler and listener
visible in [minimal.blood](../../../examples/sample/minimal.blood).
Test-only fixtures do not meet this requirement. Verify the served API
separately with the [wire checks](../../../tests/runtime/extension_examples.sh).

Advisory observation, 2026-12-30. In [commerce policy declarations](../../../examples/commerce/admin/policy.blood),
separate constructors can exclude a key argument on reads and require a key
decision on writes. Keep an independent audience check. A valid audience can
still be wrong for the operation. Measure helper code as well as call sites
before sharing this API beyond commerce. See the [policy trial](../project-goals/SKILL.md#commerce-policy-trial).

Advisory observation, 2026-12-30. Use the closed commerce Operation enum for
exhaustive policy selection before binding. Preserve stable numeric IDs for
persistence. A linear owner can enforce consumption on normal and failing
paths. It cannot establish what PostgreSQL committed. Keep ambiguous outcomes
and replay authorization explicit. See the [compiler trial](../project-goals/SKILL.md#commerce-orchestration-trial).

2026-12-30 — [Route admission](../../../bloodline/runtime/limits/route_concurrency.blood).
For a limit meant to follow a route, derive the capacity vector from the
mounted app. A positional vector can move the limit when registration order
changes. Keep the low-level constructor for callers that own the ordering.
A declaration still requires the matching admission layer. See the
[reordering check](../project-goals/SKILL.md#route-admission).

2026-12-30 — A reviewer grant or worker ticket applies to the plan that
issued it. Matching numeric scope alone cannot establish that the workspace,
model, policy and related resources match. Check these before settlement.
For Commerce, require each warehouse to hold complete units of a bundle
when fulfillment can only dispatch whole units there. See the
[operation and stock checks](../project-goals/SKILL.md#operation-and-stock-checks).

Keep database effects in the backend when adapting a typed cursor route.
Carry the verified identity and validated window together. Verify retries
across HTTP and worker entry points against the same persisted state, including
access after revocation. For fragmented reservations, try whole units at
eligible sites before rejecting, with a finite search budget under lock.
See the [live checks](../project-goals/SKILL.md#operation-and-stock-checks).

2026-12-31 — Count fields as well as bytes before building a collection.
Apply the same budgets to standalone arguments and contract validation.
A typed reader's size refusal ends decoding, even if a fallback parser
would ignore some fields. See the [measurement](../project-goals/SKILL.md#query-and-form-limits).

2026-12-31 — Allowing extra JSON names relaxes the field list only. Keep
depth, Unicode and decoded name checks on skipped values and on the
diagnostic path. Preserve the original number tokens when producing
owned values. See the [JSON checks](../project-goals/SKILL.md#json-validation).

2026-12-31 — For proxy-aware applications, apply the same transport trust
decision to client IP, scheme and host. A trusted gateway must provide a
client address. Otherwise it can become a shared quota subject. See the
[starter checks](../project-goals/SKILL.md#trusted-proxy).

2026-12-31 — Finalize security headers after response hooks. Reconcile
conflicts before appending a single block of defaults. A cookie that
appears after a cache directive must still force private handling. Check
short and long header lists against the same privacy rules. A vector scan
can select candidates. Verify each full field name and test every alignment
with a similar field before a real credential. See the
[response policy measurements](../project-goals/SKILL.md#response-policy).

2026-12-31 — Borrow the verified context through synchronous checks and
handlers. Check allocations with a heap-backed identity and verify that a
nested handler receives its own guard's result. Measure loopback throughput
separately before adding a special validation path. See the
[dispatch measurements](../project-goals/SKILL.md#catalog-dispatch).

2026-12-31 — Keep the server loop and response headers fixed when attributing
speedups to routing. Preserve the credential check even on a single field.
HTTP/1.0 can omit Host. See the
[public writer measurements](../project-goals/SKILL.md#public-writers).
