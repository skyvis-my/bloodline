# Technical assurance runners

Application workspaces can opt into six technical checks. Supply a Blood
program at `assurance/<check>.blood` for each selected check. The program runs
from the application workspace, exercises the target under test and writes a
single UTF-8 JSON object to stdout. Only run workspace code you trust and
provide test identities and targets appropriate to the environment.

Declare workspace-only component measurements in `assurance/components.json`
and checks requiring a release file in `assurance/artifacts.json`. Both are
JSON objects mapping check IDs to plain language scope descriptions. See the
[component](../assurance/components.json) and [candidate](../assurance/artifacts.json)
examples. A check cannot appear in both. Component probes always receive
`-`, even during a signed candidate run. Only `component.ID` can require one.
Quality and deployment always require the artifact. An undeclared runner
gets the selected artifact, or `-` if none was supplied.

```sh
blood run "$BLOODLINE_ROOT/tools/assurance/technical.blood" -- isolation -
blood run "$BLOODLINE_ROOT/tools/assurance/technical.blood" -- quality dist/api
```

The validator passes the artifact path or the literal `-` as the runner's
single argument. Quality and deployment always require a nonempty regular
artifact file. The other four accept `-`. When a path is supplied, the
validator hashes the file before and after running the check and requires the
runner's measured lowercase SHA-256 digest to match. For quality this digest
identifies the artifact exercised under load. For deployment it identifies the
artifact observed running in the selected environment. Reading the input file
alone does not verify the deployed or exercised version.

## Common result fields

| Field | Required value |
| --- | --- |
| `schema_version` | Integer `1` |
| `check` | The selected check ID |
| `started_at`, `finished_at` | Integer Unix seconds at the start and end of measurement, in chronological order and within the current invocation |
| `cases` | Positive count of planned scenarios |
| `passed` | Count equal to `cases` |
| `failed`, `missing`, `skipped` | Each an explicit integer `0` |
| `metrics` | Object containing all measurements named below |
| `artifact_sha256` | Observed lowercase SHA-256 digest when an artifact path is supplied |
| `baseline_sha256`, `restored_sha256` | For deployment, measure the executable before switching and after restoring. Both lowercase SHA-256 digests must match each other and differ from the candidate. |

Count cases against a plan defined before execution. Record skipped cases,
missing observations and unexpected teardown outcomes even if the remaining
scenarios pass. Supply fresh observations from the runner invocation. Each
scenario count below must be between one and `cases`, inclusive. The same
scenario can supply more than one kind of observation. Measurements are
nonnegative integers.

## Required measurements

| Check | Required scenario counts | Required zero counts | Additional requirements |
| --- | --- | --- | --- |
| `privacy` | `collection_cases`, `disclosure_cases` and exactly one of `deletion_cases` or `nonretention_cases` | `unexpected_disclosures`, `retained_records` | Check collection against purpose and disclosures against allowed fields. For stored data, verify deletion in each sampled store. Use nonretention only for a stateless flow and document what was observed. |
| `isolation` | `permitted_cases`, `cross_scope_read_cases`, `cross_scope_write_cases` | `unauthorized_reads`, `unauthorized_writes` | Use separate scopes with distinguishable fixtures. Verify permitted access and observe both the response and stored state after crossing scope. |
| `recovery` | `restore_cases`, `reconciliation_cases` | `unexplained_records` | `recovery_elapsed_ms` and `recovery_target_ms` must be positive and elapsed time must meet the target. `reconciled_records` is the positive baseline record count. `lost_records` must meet `data_loss_limit_records`, which must be smaller than the baseline count. |
| `controls` | `allowed_cases`, `denied_cases`, `audit_cases` | `control_bypasses`, `missing_audit_records` | Check enforcement in both directions and reconcile resulting audit events with the policy under test. |
| `quality` | `functional_cases`, `load_cases` | `failed_requests` | At least 100 measured `requests`. Positive `latency_p95_ms` must meet the positive `latency_limit_ms`. |
| `deployment` | `target_checks`, `smoke_checks`, `rollback_checks` | `version_mismatches`, `rollback_failures` | Observe the version running in the deployment environment, exercise service behavior and validate the rollback procedure on a designated target. |

Choose recovery and latency limits before running the scenarios. Record the
workload, target environment, scope and rationale for those limits in the
application's test plan. Round elapsed time and latency up to whole
milliseconds. A result verifies the observed scenarios and the stated
thresholds. Review of the test plan and target provenance remains necessary
for release decisions.

A successful validator exits zero and writes one normalized JSON object.
Output contains the check identity, case totals, allowlisted numeric metrics
and the verified digest when supplied. Runner logs, arbitrary JSON fields and
raw payloads stay out of the result. The validator exits nonzero for a missing
runner, a runner error or timeout, malformed output, missing or failing
measurements, and artifact or timestamp mismatches. It captures at most 64 KiB
and allows up to 15 minutes for the runner including compilation. Use the
workspace runner directly in the authorized test environment to diagnose a
failure.
