---
name: empirical-research
description: Evaluate new Bloodline asks, design ideas, defaults and performance claims against project principles, relevant skills and reproducible observations. Use for /empirical-research, feasibility questions, trade-offs and proposals whose value depends on an assumption. Skip routine edits with no research question.
---

# Empirical research

Start in the Bloodline repository root. Treat the text after
`/empirical-research` or `$empirical-research` as the question. Recover a missing
proposal from the conversation when possible. Research alone authorizes no
product rollout. If implementation was requested too, carry the findings into
the change and rerun the decisive checks.

## Define the decision

Read [AGENTS.md](../../../AGENTS.md), [design principles](../../../guides/project/DESIGN_PRINCIPLES.md)
and [project goals](../../../guides/project/PROJECT_GOALS.md). Identify the user outcome, the
current behavior and the smallest alternative worth comparing. Name the
subsystem metric, the expected observable change and a result that would
reverse the recommendation. Set criteria before measuring. If no target exists,
report the observed difference and explain what would make it meaningful.

Inspect the descriptions in [local skills](../../../tools/skills) and the available
skill catalog. Read the most relevant skill and any specialist guidance the
question needs. Extract the contracts, prerequisites and checks that affect
this decision. Check guidance against the current source and tests. Flag stale
or conflicting guidance explicitly. A skill describes intent and procedure,
while a run establishes behavior for the tested conditions.

## Test the assumption

- Check the working tree, revision and tool versions. Preserve unrelated edits.
  Trace the normal entry point to its implementation and closest test. For
  external claims, consult primary sources and record the applicable version.
- Run the smallest check capable of disproving the claim. Inspect its assertions.
  Include a boundary case or control that distinguishes competing explanations.
  For access changes verify allowed and denied outcomes and inspect side effects.
  Reject designs that weaken secure defaults or data integrity.
- Measure the baseline first. When feasible, exercise the alternative with a
  reversible local experiment in isolation. Keep inputs and protections equal.
  Use the applicable benchmark guide, fresh output directories and repeated
  runs for timing claims. Report errors and spread alongside improvements.
- Investigate surprising results and rerun after correcting setup problems.
  If only the baseline ran, label the proposed effect unverified. If blocked,
  give the missing prerequisite and the smallest decisive check still needed.
  Never infer runtime behavior from a source search alone.

## Report the decision

Lead with the recommendation and what evidence would change it. Connect the
decisive observation to a named principle and project goal. Give the command,
revision, relevant environment, actual results and links to assertions or raw
evidence. Separate observed facts from predictions. State the scope of the
result and remaining uncertainty. Keep evidence in the reply unless the task
calls for a durable artifact.

For example, to evaluate whether local cache promotion can renew a value's
lifetime, compare a warm hit with a read at the original expiry using the test
clock. A hit alone cannot distinguish renewal from preserved expiry. Redis
behavior requires its own check.

## Decide and learn

Use [design-principles](../design-principles/SKILL.md) to assess fit and
[project-goals](../project-goals/SKILL.md) to select a metric. Recommend yes
only when the design fits, a measured prototype or relevant data demonstrates
the benefit, and required protections hold. Otherwise say no with the reason,
or defer if evidence is missing. Report baseline, candidate and delta.

Record each durable lesson or owner correction under Lessons in both skills.
Capture the decision boundary in one and the metric, command and result in
the other. Link the evidence, consolidate duplicates and keep proposed changes
separate from approved guidance.

## Blind evaluation

Reserve five past PR decisions outside the examples used to derive the rules.
Give a fresh evaluator only the candidate rules and neutral alternatives,
withhold outcomes and history, then compare the recorded predictions with
actual decisions. Document misses, revise both skills and retest on unseen
cases. Commit exercises are practice only. Until five of five PR decisions
match, keep inferred preferences advisory. The owner approved the five principles and 8/8 target.
