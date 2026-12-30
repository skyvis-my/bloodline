# Security regression coverage

Use the [OWASP API Security Top 10 (2023)](https://owasp.org/API-Security/editions/2023/en/0x11-t10/) and [OWASP Top 10 (2025)](https://owasp.org/Top10/2025/) as review checklists. Passing the tests establishes specific behavior in the tested application. It cannot certify an arbitrary deployment.

## Local verification on 28 December 2026

Blood 0.0.25 on macOS arm64, using the native tooling migration. The workspace runs the shared library tests once. The generated starter runs its API tests and the extension workspace runs the tests declared by its installed modules. Each workspace still has separate compilation and release checks.

| Check | Result |
|---|---|
| `BLOOD_NO_VERDICT_CACHE=1 sh tests/verify.sh` | 481/481 workspace tests and 3/3 starter tests passed. All five invalid programs were rejected as expected. |
| Optional modules | 53/53 extension tests passed. Core and unused-extension release binaries were byte-identical at 1,216,499 bytes each on this host. |
| [Generated contract cases](peers/generated.jsonl) | 27/27 passed, including authorization before validation |
| [HTTP comparison](#ten-peer-frameworks) | 297/297 shared checks and 4/4 Bloodline-specific checks passed. The other 40 observations are informational. |
| Advisory review | The native review self-check passed and the live feed matched all seven reviewed records. |
| `sh tests/tools.sh` | CLI, generator, slice and schema checks passed, including live OTLP forwarding, retries and shutdown flushing. |
| `blood run guides/site/check.blood` | 459 local links and resources checked. |

### Catalog qualification

The native qualification suite passed locally with Go 1.27.5. In an isolated Linux arm64 VM the container recovered after saturation at both 512 connections under 32 MiB and 1,024 connections under 64 MiB. The pressure check reduced admission from eight to four to zero, kept the existing connection usable and recovered when pressure cleared.

The earlier [shared-host run](catalog-shared.jsonl) passed all three five-second intervals, including response, allocation, memory and latency checks. With 32 connections and two wrk threads, the median was 32,184 requests/s, the highest interval p99 was 147.33 ms and the highest sampled RSS was 1,904 KiB. Other builds and tests ran concurrently. The [host snapshot](peers/legacy/env.jsonl) recorded a one-minute load average of 35.38 on 14 logical CPUs. These runs cannot isolate the effect of the listener changes. See [container capacity tests](../../guides/OPERATIONS.md) for separate saturation and recovery results.

The sample release linked only to libSystem on this host. With an empty executable search path it served `GET /users/42` with 200 and `GET /orders/42` without credentials with 403.

#### Earlier reference run

After the [test port change](https://github.com/skyvis-my/bloodline/commit/f5d66f8), `sh tests/qualification.sh` passed with Go 1.27.5. It checked four OpenAPI operations, Go race and vet checks, worker failover, shared quotas, reload recovery and allocation limits. The [raw intervals](catalog.jsonl) show 109,787 median requests/s, 0.509 ms worst interval p99 and 2,624 KiB maximum sampled RSS for GET `/items/42` with two wrk threads and 32 connections over 15.2 seconds. A separate 24-hour soak was active on this host. Use these figures only to check release thresholds. The soak is excluded from this report.

## What is enforced and what you own

| API risk | Bloodline evidence | Application or deployment responsibility |
|---|---|---|
| API1 Object authorization | [Account fixture](../../bloodline/security/security_policy_tests.blood) checks ownership on reads and writes | Bind the verified principal to the actual tenant and resource on every access |
| API2 Authentication | [Session tests](../../bloodline/security/session_tests.blood) cover expiration, cookie scope and CSRF | Verify credentials, handle revocation, protect keys and require TLS |
| API3 Property authorization | [Write allowlist](../../bloodline/security/security_policy_tests.blood) and [contract checks](../../bloodline/contract_tests.blood) | Declare closed shapes and authorize sensitive fields separately |
| API4 Resource consumption | [Concurrency](../../bloodline/runtime/limits/backpressure_tests.blood), [budgets](../../bloodline/runtime/limits/budget_tests.blood) and [limits](../../bloodline/security/protection_tests.blood) | Enable appropriate limits and bound connections, uploads, downstream work and costs |
| API5 Function authorization | [Reader and editor roles](../../bloodline/security/security_policy_tests.blood) | Supply real role and permission policy |
| API6 Sensitive flows | [Quota](../../bloodline/security/protection_tests.blood) and [replay](../../bloodline/commands/replay_tests.blood) primitives | Define business limits and coordinate across instances with durable state |
| API7 Server-side request forgery | [Trace propagation](../../bloodline/observability/propagation_tests.blood) restricts trace headers only | Restrict outbound destinations, DNS, redirects and network access separately |
| API8 Configuration | [Strict registration](../../bloodline/validation/strict_tests.blood) checks public declarations, body caps, documentation and writes | Select strict registration and enforce edge protections on transport failures |
| API9 Inventory | [Schema metadata](../../bloodline/contracts/schema_metadata_tests.blood) and [policy tests](../contracts/policy_test.blood) | Compare deployed routes, independently exposed probes and retired versions against reviewed inventory |
| API10 Upstream data | Typed contracts can validate declared data | Validate upstream responses, bound time and size, authenticate providers and handle outages |

For the web Top 10, these also address parts of A01, A02, A06, A07 and A10. The dependency review below contributes to A03 and A08. A04 still requires reviewed cryptography and transport configuration. For A05, typed inputs still require parameterized queries and context-specific output encoding. A09 requires enabled logging, a monitored sink, retention and alerting. See [operational defaults](../../SECURITY.md) and [OTLP tests](../contracts/otlp_test.blood).

## Ten peer frameworks

The [current comparison](../../bench/dx/features/CONTRACTS.md) runs the same HTTP scenarios against Bloodline and ten JavaScript peers. The [original testing references](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/features/CONTRACTS.md) document the earlier cohort that informed the cases. The fixtures use synthetic identities on loopback. They test response behavior and cannot establish the quality of real authentication.

On 28 December 2026, all eleven applications passed 27 shared cases. Bloodline also passed all four policy-specific assertions, including rejecting JSON with missing or incorrect media type. The ten peers' four additional outcomes are observations. The [341 response records](peers/contracts.jsonl) record status, JSON agreement, content type, Allow and protective headers. The [environment](peers/environment.txt) records tool versions. Use the [fixture setup](../../bench/dx/features/README.md) before rerunning.

```sh
blood pkg fetch
blood test
blood check
blood lint
blood run tools/operations/blood_review.blood -- --live
blood run bench/dx/features/contracts.blood -- --report tests/security/peers
npm ci --ignore-scripts --prefix bench/dx
out=$(mktemp -d)
sh bench/dx/features/run.sh "$out/run"
```

## Dependency maintenance

[Dependabot configuration](../../.github/dependabot.yml) requests weekly version updates for GitHub Actions, the Go edge module, the Docker base image and npm and Bun fixtures. Review update PRs against their upstream release notes and rerun affected tests. This file does not enable repository security alerts or automatically merge fixes. See [GitHub’s options reference](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference).

For each advisory affecting a deployed component, record the affected and fixed versions, the deployed inventory and the owner. Upgrade or document mitigation, rerun the relevant contract and release tests and confirm the deployed version before closing the item. Track operating system packages and the actual built image separately.

## Blood advisory review

The [upstream Blood notices](https://github.com/anomalyco/blood/security/advisories) contained 16 published records on 29 December 2026 UTC. Seven list 0.0.23 as patched and nine list 0.0.24. The review snapshot pins Blood 0.0.27. The workspace now includes the local `bloodline_core` package, which declares no dependencies. The capability grants are unchanged. None of these records supplied a CVE identifier. The [review snapshot](blood-review.json) records each GHSA ID and modification timestamp.

- [GHSA-28cp-gxh2-gvj6](https://github.com/anomalyco/blood/security/advisories/GHSA-28cp-gxh2-gvj6)
- [GHSA-3fm7-8g2x-5g6g](https://github.com/anomalyco/blood/security/advisories/GHSA-3fm7-8g2x-5g6g)
- [GHSA-43mg-34j6-59rp](https://github.com/anomalyco/blood/security/advisories/GHSA-43mg-34j6-59rp)
- [GHSA-6hgx-547f-566m](https://github.com/anomalyco/blood/security/advisories/GHSA-6hgx-547f-566m)
- [GHSA-6hmg-c4g4-8mvr](https://github.com/anomalyco/blood/security/advisories/GHSA-6hmg-c4g4-8mvr)
- [GHSA-7v7q-6j9q-867j](https://github.com/anomalyco/blood/security/advisories/GHSA-7v7q-6j9q-867j)
- [GHSA-8f2p-m5hr-pj66](https://github.com/anomalyco/blood/security/advisories/GHSA-8f2p-m5hr-pj66)
- [GHSA-8rpm-297q-vcrf](https://github.com/anomalyco/blood/security/advisories/GHSA-8rpm-297q-vcrf)
- [GHSA-fpr7-g92f-9774](https://github.com/anomalyco/blood/security/advisories/GHSA-fpr7-g92f-9774)
- [GHSA-g3q9-9p8c-499c](https://github.com/anomalyco/blood/security/advisories/GHSA-g3q9-9p8c-499c)
- [GHSA-grfh-x6xf-757m](https://github.com/anomalyco/blood/security/advisories/GHSA-grfh-x6xf-757m)
- [GHSA-hx98-jqvw-jc2w](https://github.com/anomalyco/blood/security/advisories/GHSA-hx98-jqvw-jc2w)
- [GHSA-jg86-mxm3-g2xj](https://github.com/anomalyco/blood/security/advisories/GHSA-jg86-mxm3-g2xj)
- [GHSA-rwhq-j9vj-42q8](https://github.com/anomalyco/blood/security/advisories/GHSA-rwhq-j9vj-42q8)
- [GHSA-wgh9-v49f-7gq7](https://github.com/anomalyco/blood/security/advisories/GHSA-wgh9-v49f-7gq7)
- [GHSA-xmp2-4vp4-q4ch](https://github.com/anomalyco/blood/security/advisories/GHSA-xmp2-4vp4-q4ch)

The verify workflow checks the installed compiler version and exact content of the library manifest, workspace and lockfile. The scheduled workflow compares the public feed weekly. The live command fails on an unreadable, empty or possibly truncated feed or a changed notice set. On a change, review the vendor's scope and patched releases, update affected dependencies, run the regression suite and update the reviewed metadata in the same reviewed change. Do not automatically accept a changed snapshot.

Coverage is limited to this upstream feed and pinned inputs. It excludes undisclosed issues, independent CVE sources, operating system and container packages, peer fixture dependencies and downstream application dependencies. The compiler version check cannot authenticate the compiler binary. Production release qualification requires separate platform and supply-chain controls.
