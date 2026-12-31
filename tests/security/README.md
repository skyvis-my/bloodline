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

### Security regression gate

Run `blood run tools/security_regression.blood` from the checkout. It executes the named cases below
in bounded steps: 16 MiB captured per step, 300 seconds per test step and 900 seconds per build step,
with the verdict cache disabled so every case actually runs. A truncated, timed out, skipped, refused
or partially executed step fails the gate, and the last line reports the peak step size so output growth
is visible. The bounds are fixed on purpose: split a step rather than raising a cap.

Use `blood run tools/security_regression.blood -- --quick` for the library cases only, `-- --offline` to drop the
live advisory feed check, `-- --group=NAME` to select one group (`library`, `pack`, `gate`, `supply`) and
`-- --json` for the machine-readable report. Script arguments follow `--`, otherwise `blood` consumes them.
`tests/verify.sh` runs the `pack` and `gate` groups serially after its parallel lanes, because those are
the cases the workspace suite does not otherwise reach.

On 31 December 2026, Blood 0.0.28 on macOS arm64, the offline scope passed 31 of 31 steps in 31 seconds, peak step
20,557 bytes: 17 library steps, 7 extension-pack steps and 7 gate steps, two of which are the route-inventory and
OpenAPI observations. The pack cases cover the declared trusted origin signing in on the cookie rule and a mistyped
storage root that is refused until creating one is asked for. The live advisory feed was refused by the unauthenticated
GitHub quota during that first run, so the supply lane is recorded as untested in [the ledger](#skill-effectiveness-ledger), not as
passed. Four mechanisms came out of the current advisory review and are registered beside the code that owns them: an
Accept header over its line, entry or value bounds is refused without parsing further, an unsafe download disposition is
refused before the reply starts, a guarded route is answered for HEAD by the same policy as for GET, and a rewritten
target such as `/login/` or `/logi%6e` gets the status and body an unknown route gets while an encoded separator is
refused at framing.

The supply lane reads the upstream advisory feed over HTTPS. GitHub answers 60 unauthenticated requests an hour, so
a busy day can exhaust it; the check then fails closed and names the remedy rather than passing quietly. Run with
`-- --offline` to drop that one step and report the lane as untested, or put a `machine api.github.com` entry in
`~/.netrc` — the feed request uses `--netrc-optional`, so a token is read from the host and never appears in the
process arguments or in this repository.

### Tracing an advisory

Start with the upstream failure and identify the first decision Bloodline can make.
The [design guide](../../guides/project/DESIGN_PRINCIPLES.md#check-each-decision-as-early-as-the-facts-allow)
defines four questions. **Identity** covers how a value is interpreted. **Authority**
covers who can supply or receive it. **Budget** covers how much work it creates.
**Completion** covers what may survive a failure.

Before running even a filtered group, the [gate](../../tools/security_regression.blood)
checks the advisory tables below. Each row needs a linked identifier, affected versions
and fix, a decision, one primary cause and a registered test ID. The same advisory can
inform two different boundaries. Each advisory and test pair must be unique. The gate
checks the reviewed row count to catch accidental deletions. It never runs a command
from this document. A filtered run checks the links but executes only the selected groups.
Reviewers still verify the source and whether the named suite proves the stated decision.

The 74 links cover 68 distinct CVEs from 2024–2026, one earlier cache CVE and three
GHSA-only labels. Two CVEs apply at two boundaries. A link identifies a local safeguard.
External proxy behavior, browser delivery and unsupported data formats remain outside
the proof described in each row.

### Route registration

Repeated changes to Spring field matching and Fastify header normalization illustrate
why a single rule must survive every binding path. The [registration tests](../../bloodline/routing/argument_policy_tests.blood)
run as `api3.argument-policy`. All four failed before the corresponding changes.
Bloodline now checks the final mounted pattern before listening, including ordinary
public routes. Keep one argument per source and name. Merge overlapping bounds into
one rule, correct inverted limits and bind required captures to the final path.
Headers use HTTP token syntax and ignore ASCII case. Query and path names compare
exactly. The same spelling in two different sources is valid. Optional typed path slots
may be absent. A zero text maximum retains its existing meaning under transport limits.

On 31 December 2026, Blood 0.0.28 on macOS arm64, the working tree based on
`5e1d55ec` passed 1,131/1,131 uncached workspace tests. The gate checked 74 links
and passed 57/57 steps including live supply in 92 seconds, peak 21,099 bytes.
The earlier offline ledger row is unchanged. The gate's `--self-test` checks a
valid record followed by a duplicate, malformed identifier, build-only reference,
unknown cause or empty decision. Isolated review copies also confirmed refusal
of a deleted record, an unregistered test and missing version evidence.

### Composing policies

A later declaration must preserve every earlier requirement. The Fastify registered
schema [review](#header-identity-and-typed-routes-20242026) also applies when one
builder adds validation to another. [Composition tests](../../bloodline/contracts/composition_tests.blood)
exercise the 64-argument boundary, disjoint layers and competing schema owners.
[Shape tests](../../bloodline/contracts/shape_tests.blood) cover duplicate declarations
before and after indexing. [Body limits](../../bloodline/routing/chains/chain_tests.blood)
retain the smallest explicit feature cap. [Fault tests](../../bloodline/http/responses/fault_override_tests.blood)
check that a refusal survives mapping, hooks and generated documentation routes.
See the [migration rules](../../guides/MIDDLEWARE.md#register-a-chain).

On 31 December 2026 the Blood 0.0.28 working tree based on `5e1d55ec` passed
1,138/1,138 uncached workspace tests on macOS arm64. The 74 advisory links still
resolve. The full gate passed 60/60 steps including live supply in 110 seconds,
peak 30,355 bytes. The three new suites are `api3.contract-composition`,
`api3.shape-declarations` and `api5.refusal-status`. The daily ledger retains the
earlier offline result.

### Cache privacy review

Later on 31 December 2026, the full gate passed 37/37 steps in 76 seconds with Blood 0.0.28 on macOS arm64.
It ran 20 library steps, 9 pack steps, 7 gate steps and the live supply check. The largest step captured 21,099
of 16,777,216 bytes. The original daily ledger row covers only the earlier offline run. This follow-up reviewed
four advisories, confirmed existing CORS coverage and registered five steps including the pack scaffold.

A route being public tells us who may call it. It cannot establish that two callers should receive the same representation. The dispatcher makes the storage decision after response hooks. The [generated cache pack](../../extensions/response-cache/extension_cache_tests.blood) checks that adding conditional reads preserves this decision and still tags anonymous replies.

| Upstream advisory | Affected versions and fix | Bloodline check | Cause | Regression |
|---|---|---|---|---|
| [Flask CVE-2023-30861](https://github.com/advisories/GHSA-m2qf-hxjv-5gpq) | Before 2.2.5 and 2.3.0 to 2.3.1, fixed in 2.2.5 and 2.3.2 | Session refresh could omit cookie variation. A late Set-Cookie makes the final response non-storable. | Authority | api2.credential-cache |
| [Django CVE-2026-35193](https://github.com/advisories/GHSA-qpc8-7fxc-cm4p) | 5.2 before 5.2.15 and 6.0 before 6.0.6, fixed in those releases | Cache variation could omit Authorization. Credential presence overrides public storage directives. | Authority | api2.credential-cache |
| [Netty CVE-2026-59903](https://github.com/advisories/GHSA-8c42-7qj2-3j46) | Through 4.1.136.Final and 4.2.0.Final to 4.2.16.Final, fixed in 4.1.137.Final and 4.2.17.Final | CORS replaced existing Vary fields. The existing Origin test checks preservation and is now in the gate. | Authority | api8.cors-vary |
| [Fiber GHSA-26f4-f934-rwvx](https://github.com/gofiber/fiber/security/advisories/GHSA-26f4-f934-rwvx) | 3.0.0 through 3.7.0, fixed in 3.8.0 | Cache entries could lose correspondence with the original request or response. Bloodline's pack derives validators without storing proxy responses. The related 304 test checks that a truncated policy cannot authorize reuse. | Identity | pack.cache.privacy |

### Cross-origin policy review

On 31 December 2026, Blood 0.0.28 on macOS arm64, the follow-up gate passed 38/38 steps in 61 seconds, including the live supply check. The largest step captured 21,099 of 16,777,216 bytes. The first run caught a renamed helper in the generated auth pack. After restoring its shared name, all four auth checks and all 1,089 uncached workspace tests passed. The daily ledger retains the earlier offline run. This review covered four more advisories and added one gate step.

The [origin policy suite](../../bloodline/security/origin_policy_tests.blood) runs as `api8.cors-policy`. The six tests cover configuration shared with sessions, explicit header names, grant conflicts, ambiguous OPTIONS requests, preflight limits and credential restrictions. They exercise the HTTP dispatcher directly. WebSocket upgrades and external proxies have separate policies.

| Upstream advisory | Affected versions and fix | Bloodline check | Cause | Regression |
|---|---|---|---|---|
| [Fiber CVE-2024-25124](https://github.com/advisories/GHSA-fmg4-x8pw-hjhg) | Fiber v2 before 2.52.1, fixed in 2.52.1 | Wildcard origins could be combined with credentials. Bloodline already refused wildcard origins. A hook cannot add credentials outside the configured policy. | Authority | api8.cors-policy |
| [Glances CVE-2026-46608](https://github.com/advisories/GHSA-87qc-fj39-wccr) | Advisory lists versions before 4.5.5, fixed in 4.5.5 | A multi-origin configuration fell back to a wildcard. The existing two-origin check grants each listed origin separately. Conflicting or duplicate response grants now suppress access. | Authority | api8.cors-vary |
| [RabbitMQ GHSA-p3hp-v9wh-ghm7](https://github.com/rabbitmq/rabbitmq-server/security/advisories/GHSA-p3hp-v9wh-ghm7) | 3.13, 4.0, 4.1 and 4.2 before 3.13.15, 4.0.20, 4.1.11 and 4.2.6 respectively | Wildcard configuration led to origin reflection with credentials. Only the configured origin can appear in a grant. | Authority | api8.cors-policy |
| [Google ADK Java CVE-2026-107858](https://github.com/advisories/ghsa-2pr8-78jh-mm95) | Development server from 0.1.0 and Maven plugin from 0.3.0, both fixed in 1.13.0 | The development server trusted unrelated origins. The HTTP checks cover explicit localhost ports and reject ambiguous or missing preflight identity. | Authority | api8.cors-policy |

### Request representation review

On 31 December 2026, Blood 0.0.28 on macOS arm64, the full gate passed 39/39 steps in 63 seconds, including the live supply check. Peak output was 21,099 bytes. This review covered seven advisories and registered one step with six tests. Four reproduced earlier acceptance of ambiguous declarations or unsupported codings. Two preserve existing boundary and part-header rules. All 1,095 workspace tests ran uncached and passed. The daily ledger retains the earlier offline run.

[Media tests](../../bloodline/http/media_tests.blood) run under `api8.media-declarations`. The built-in decoders check the representation before reading the body. Uploads and downloads share the parameter grammar, with separate limits for attachment metadata. These checks cover Bloodline's parser and dispatcher. A gateway that transforms request bodies needs its own tests.

| Upstream advisory | Affected versions and fix | Bloodline check | Cause | Regression |
|---|---|---|---|---|
| [Fastify CVE-2026-3419](https://github.com/advisories/GHSA-573f-x89g-hqp9) | 5.7.2 through 5.8.0, fixed in 5.8.1 | Partial subtype matches admitted malformed types. The declaration must be valid through its final byte. | Identity | api8.media-declarations |
| [Fastify CVE-2026-25223](https://github.com/advisories/GHSA-jx2c-rxcm-jvmq) | Before 5.7.2, fixed in 5.7.2 | Parsing and validation disagreed about whitespace. JSON validation rejects trailing subtype text and validates parameters. | Identity | api8.media-declarations |
| [Mercurius CVE-2025-64166](https://github.com/advisories/GHSA-v66j-6wwf-jc57) | Through 16.3.0, fixed in 16.4.0 | A different body type could reach JSON processing. Only the declared JSON type selects this decoder. | Identity | api8.media-declarations |
| [body-parser CVE-2026-111181](https://github.com/advisories/GHSA-27r3-jxmh-p828) | Before 1.20.9 and 2.0.0 through 2.3.x, fixed in 1.20.9 and 2.4.0 | Compressed stream completion mishandled trailing data. Bloodline rejects unsupported content codings before decoding. | Completion | api8.media-declarations |
| [Rack CVE-2026-142594](https://github.com/advisories/GHSA-r243-pfwh-7rpx) | Before 2.2.26, 3.0.0 to before 3.1.24 and 3.2.0 to before 3.2.9, fixed in 2.2.26, 3.1.24 and 3.2.9 | Substring matching selected unintended boundaries. Both upload paths require a single parameter named boundary. | Identity | api8.media-declarations |
| [Rack CVE-2026-26962](https://github.com/advisories/GHSA-rx22-g9mx-qrhv) | 3.2.0 through 3.2.5, fixed in 3.2.6 | Folded headers retained line breaks in parsed metadata. File declarations reject folded values. | Identity | api8.media-declarations |
| [python-multipart CVE-2026-42561](https://github.com/advisories/GHSA-pp6c-gr5w-3c5g) | Before 0.0.27, fixed in 0.0.27 | Unbounded part headers exhausted resources. The existing part-header budget accepts exactly the limit and refuses one byte more. | Budget | api8.media-declarations |

### Trace context and collector privacy review

On 31 December 2026, Blood 0.0.28 on macOS arm64, all 1,099 uncached workspace tests and 41/41 gate steps passed. The gate took 54 seconds with a peak step of 21,099 bytes. It included the live supply check. This follow-up reviewed six advisories and registered two additional steps. The single daily ledger entry retains the earlier offline measurement.

The [propagation suite](../../bloodline/observability/propagation_tests.blood) exercises copied metadata on trusted and untrusted calls, local entropy failure and redacted trust errors. The [inbound suite](../../bloodline/observability/observe_tests.blood) runs as `api4.trace-input`. The [loopback suite](../contracts/otlp_test.blood) runs with `--privacy` as `gate.otlp-privacy`. It verifies the collector's actual request path independently of event output. No external collector is required.

| Upstream advisory | Affected versions and fix | Bloodline decision | Cause | Regression |
|---|---|---|---|---|
| [OpenTelemetry Python CVE-2026-114603](https://github.com/advisories/GHSA-xcq7-p3pf-p88h) | API through 1.45.0, fixed in 1.45.1 | Unbounded tracestate parsing consumed excessive work. Ignore tracestate and bound the parent field before parsing. | Budget | api4.trace-input |
| [OpenTelemetry Java CVE-2026-45292](https://github.com/advisories/GHSA-rcgg-9c38-7xpx) | API and trace propagators through 1.61.0, fixed in 1.62.0 | Baggage extraction could allocate without a bound. Clear copied baggage without decoding it. | Budget | api7.trace-propagation |
| [Micrometer CVE-2026-59323](https://spring.io/security/cve-2026-59323/) | Brave bridge through 1.4.13, 1.5.0–1.5.12, 1.6.0–1.6.6 and 1.7.0. Fixed in 1.4.14, 1.5.13, 1.6.7 and 1.7.1 | Baggage expansion consumed memory. Granting parent trust does not enable baggage extraction. | Budget | api7.trace-propagation |
| [OpenTelemetry Go CVE-2026-81870](https://github.com/advisories/GHSA-8wmf-6v46-5gfg) | OTLP trace exporters 1.5.0–1.44.0, fixed in 1.45.0 | Exporter configuration logs exposed endpoint URLs. Use a separate origin for diagnostics and redact rejected URLs. | Authority | gate.otlp-privacy |
| [OpenTelemetry Go CVE-2026-162188](https://github.com/advisories/GHSA-49pp-h3pg-v763) | Trace and metric exporters before 1.48.0, log exporters before 0.24.0, fixed in those releases | Malformed attribute text could prevent a batch from being exported. Bloodline already uses a fixed span attribute list and excludes raw request headers. Its exporter uses JSON. | Completion | api4.trace-input |
| [follow-redirects CVE-2026-111756](https://github.com/advisories/GHSA-q3jh-wrc6-jgq8) | 1.16.0, fixed in 1.16.1 | A different header representation escaped removal. Clear every occurrence regardless of case. The collector transport independently refuses redirects. | Authority | api7.trace-propagation |

### Cookie identity and scope review

On 31 December 2026, Blood 0.0.28 on macOS arm64 passed 1,104 uncached workspace tests and 42/42 security steps, including the live supply check. The gate took 59 seconds and peaked at 21,099 bytes per step. This follow-up reviewed six advisories and added one step. The daily ledger retains the earlier offline run.

The [cookie scope suite](../../bloodline/security/cookie_scope_tests.blood) runs as `api2.cookie-scope`. Four tests initially failed across prefix enforcement, path validation, cookie storage in the test client and the size limit. The fifth confirms that the session reader already treated lookalike names like absent credentials. The [auth pack](../../extensions/auth/src/storage/settings_tests.blood) also rejects malformed paths at setup.

Bloodline checks the 4,096-byte name plus value limit and the 1,024-byte path limit before writing a cookie. These limits follow the [IETF cookie draft's storage rules](https://datatracker.ietf.org/doc/html/draft-ietf-httpbis-rfc6265bis-22#section-5.7). Bloodline applies the [four prefix requirements](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Set-Cookie#cookie_prefixes) in any ASCII case as a conservative policy. Lookup still matches names exactly.

| Upstream advisory | Affected versions and fix | Bloodline decision | Cause | Regression |
|---|---|---|---|---|
| [Hono CVE-2026-39410](https://github.com/advisories/GHSA-r5rp-j6wh-rvv4) | Before 4.12.12, fixed in 4.12.12 | Unicode trimming changed a cookie name. Only spaces and tabs count as padding around a name. | Identity | api2.cookie-scope |
| [Hono CVE-2026-29086](https://github.com/advisories/GHSA-5pq2-9x2x-5p6w) | Before 4.12.4, fixed in 4.12.4 | Domain and path strings could introduce attributes. Helpers issue host-only cookies and validate the entire path. | Identity | api2.cookie-scope |
| [jshttp cookie CVE-2024-47764](https://github.com/advisories/GHSA-pxg6-pf52-xh8x) | Before 0.7.0, fixed in 0.7.0 | Invalid characters changed serialized fields. Reuse the token check for names and reject paths that would be split or trimmed. | Identity | api2.cookie-scope |
| [Hono CVE-2026-47675](https://github.com/advisories/GHSA-3hrh-pfw6-9m5x) | Before 4.12.21, fixed in 4.12.21 | Free-form SameSite and Priority values changed attributes. Bloodline already uses a SameSite enum and exposes no Priority string. | Identity | api2.cookie-scope |
| [Undici CVE-2026-9679](https://github.com/advisories/GHSA-p88m-4jfj-68fv) | Before 6.27.0, 7.0.0 to before 7.28.0 and 8.0.0 to before 8.5.0, fixed in 6.27.0, 7.28.0 and 8.5.0 | Percent decoding changed cookie data into delimiters. The test client preserves encoded text. | Identity | api2.cookie-scope |
| [AsyncHttpClient CVE-2026-107226](https://github.com/advisories/GHSA-p2jm-6hj6-9rjg) | 2.1.0–2.16.1 and 3.0.0–3.0.13, fixed in 3.0.14 | Plaintext responses could change Secure cookies. Bloodline's test client checks prefix attributes. It does not model browser transport, domain or path delivery rules. Verify HTTPS separately. | Authority | api2.cookie-scope |

### Query and form parameter review, 2024–2026

On 31 December 2026, Blood 0.0.28 on macOS arm64 passed all 1,110 uncached workspace tests and 45/45 security steps, including the live supply check. The gate ran in 61 seconds with a peak step of 21,099 bytes. This follow-up reviewed nine advisories and registered three steps with 38 tests. The daily ledger retains the earlier offline run.

The [parameter budget tests](../../bloodline/validation/parameter_budget_tests.blood) run as `api4.parameter-budgets`. A declared query argument used to accept 65 fields. The same route now accepts 64 and returns 413 for 65, even when the last field is unrelated. A guard denial still takes precedence. The decoder accepts exactly 8,192 raw bytes and refuses one more before decoding. The HTTP request line has a separate limit.

The [strict field tests](../../bloodline/validation/fields_tests.blood) run as `api4.form-fields`. The strict reader already refused excess fields, but reserved storage first. Moving the count check before allocation reduced measured heap allocations from one to zero for the 65-field fixture. The [schema tests](../../bloodline/validation/query_schema_tests.blood) run as `api4.query-schema`. They retain custom limits and explicit repeated names. These checks cover the framework decoders. Callers that parse raw query text must set their own limits.

| Upstream advisory | Affected versions and fix | Bloodline decision | Cause | Regression |
|---|---|---|---|---|
| [body-parser CVE-2024-45590](https://github.com/advisories/GHSA-qwcr-r2fm-qrc7) | Before 1.20.3, fixed in [1.20.3](https://github.com/expressjs/body-parser/releases/tag/1.20.3) | The release introduced a finite default nesting depth for URL-encoded data. Bloodline keeps forms flat. | Budget | api4.parameter-budgets |
| [Rack CVE-2025-46727](https://github.com/advisories/GHSA-gjh7-p2fx-99vx) | Before 2.2.14, 3.0 to before 3.0.16 and 3.1 to before 3.1.14, fixed in those releases | Parameter count was unbounded. Check count as well as bytes on every argument decoding path. | Budget | api4.parameter-budgets |
| [Rack CVE-2025-61919](https://github.com/advisories/GHSA-6xw4-3v39-52mm) | Before 2.2.20, 3.0 to before 3.1.18 and 3.2 to before 3.2.3, fixed in those releases | Reading a complete form without a cap exhausted memory. Keep the transport limit and the independent 65,536-byte form check. | Budget | api4.parameter-budgets |
| [body-parser CVE-2025-13466](https://github.com/advisories/GHSA-wqch-xfxh-vrr4) | 2.2.0, fixed in 2.2.1 | Many parameters fit inside a small body. Reject the count before allocating field storage. | Budget | api4.parameter-budgets |
| [Go net/url CVE-2025-61726](https://pkg.go.dev/vuln/GO-2026-4341) | Before 1.24.12 and 1.25.0 to before 1.25.6, fixed in 1.24.12 and 1.25.6 | Query parsing also served form input. Enforce field budgets independently of transport byte limits. | Budget | api4.parameter-budgets |
| [qs CVE-2025-15284](https://github.com/advisories/GHSA-6rw7-vpxm-498p) | Before 6.14.1, fixed in 6.14.1 | Bracket spellings had different array limits. Count every repeated field before mapping its name. | Budget | api4.parameter-budgets |
| [qs CVE-2026-2391](https://github.com/advisories/GHSA-w7fw-mjwx-w883) | 6.7.0–6.14.1, fixed in 6.14.2 | Comma splitting created additional elements. Bloodline keeps each value as a single string. | Budget | api4.parameter-budgets |
| [qs CVE-2026-82562](https://github.com/advisories/GHSA-x5fp-wj9c-mxmx) | 6.14.2–6.15.3, fixed in 6.16.0 | Combining bracket and comma syntax changed limit enforcement. Test plain, indexed and unindexed forms together. | Budget | api4.parameter-budgets |
| [Rack CVE-2026-142591](https://github.com/advisories/GHSA-f7cc-57h7-qrcg) | Before 2.2.26, 3.0 to before 3.1.24 and 3.2 to before 3.2.9, fixed in those releases | Separator matching allocated backtracking state. Count literal ampersands with a byte scan. | Budget | api4.parameter-budgets |

### JSON validation review, 2024–2026

On 31 December 2026, Blood 0.0.28 on macOS arm64 passed 1,117 uncached workspace tests and 48/48 security steps with the live supply check. The gate took 63 seconds and peaked at 21,099 bytes per step. This follow-up reviewed seven CVEs and one additional advisory, registering three steps with 28 tests. The daily ledger retains the earlier offline run.

The [JSON boundary tests](../../bloodline/validation/json_boundary_tests.blood) run as `api3.json-boundaries`. Each of the seven tests failed before the change. The [envelope suite](../../bloodline/http/responses/envelope_tests.blood) runs as `api3.json-envelopes` and the [borrowed JSON suite](../../bloodline/http/borrow_tests.blood) as `api4.json-borrow`. The existing command and borrowed readers provided the 16-level policy. A second check at each decoder matters because raw object helpers can run without an HTTP dispatcher.

Object helpers check the bytes before building a value so a decimal keeps its original precision. A shape can still accept extra names. Previously the small streaming parser could skip their values while the document parser used a different depth and Unicode policy. Both paths now check the entire input. Detailed errors identify a duplicate in undeclared data at the root without reflecting the extra name. A raw JSON document and a prebuilt application value have different guarantees. `partial_batch` still expects the caller to have validated the bytes.

| Upstream advisory | Affected versions and fix | Bloodline decision | Cause | Regression |
|---|---|---|---|---|
| [Newtonsoft.Json CVE-2024-21907](https://github.com/advisories/GHSA-5crp-9r3c-p9vr) | Before 13.0.1, fixed in 13.0.1 | Deep values exhausted resources. Include both arrays and objects in the nesting count. | Budget | api3.json-boundaries |
| [Json-smart CVE-2024-57699](https://github.com/advisories/GHSA-pq2g-wx69-c263) | 2.5.0 and 2.5.1, default modes fixed in 2.5.2 | Parser options affected depth enforcement. Use the same explicit settings for ordinary and detailed validation. | Budget | api3.json-boundaries |
| [Jackson core CVE-2025-52999](https://github.com/FasterXML/jackson-core/security/advisories/GHSA-h46c-h94j-95f3) | Before 2.15.0, fixed in 2.15.0 | Deep traversal risked stack exhaustion. Check depth before walking the document. | Budget | api3.json-boundaries |
| [orjson CVE-2025-67221](https://github.com/advisories/GHSA-hx9q-6w63-j58v) | Before 3.11.6, fixed in 3.11.6 | Serialization had a separate recursion issue. Input limits cover values admitted here. They give no guarantee about arbitrary application-built output. | Budget | api3.json-boundaries |
| [Jackson core CVE-2026-29062](https://github.com/advisories/GHSA-6v53-7c9g-w56r) | 3.0.0 to before 3.1.0, fixed in 3.1.0 | Some input readers missed a depth constraint. Exercise streaming and document paths independently. | Budget | api4.json-borrow |
| [MessagePack-CSharp CVE-2026-48512](https://github.com/advisories/GHSA-cj9g-3mj2-g8vv) | Before 2.5.301 and 3.0 to before 3.1.7, fixed in 2.5.301 and 3.1.7 | JSON conversion used separate recursive paths. Validate before returning an owned object or batch. | Budget | api3.json-boundaries |
| [flatted CVE-2026-32141](https://github.com/advisories/GHSA-25h7-pfq9-p65f) | Before 3.4.0, fixed in 3.4.0 | Reference revival could recurse after parsing. Bloodline does not revive reference graphs. No equivalent change was needed. | Budget | api3.json-boundaries |
| [Go MCP SDK GHSA-q382-vc8q-7jhj](https://github.com/advisories/GHSA-q382-vc8q-7jhj) | Through 1.4.0, fixed in 1.4.1 | Inconsistent key interpretation could change which value survived. Require unique decoded names even in otherwise ignored subtrees. | Identity | api3.json-boundaries |

### Trusted proxy review, 2024–2026

On 31 December 2026, Blood 0.0.28 on macOS arm64 passed all 1,117 uncached workspace tests and 50/50 security steps, including the live supply check. The gate took 74 seconds with a peak step of 21,099 bytes. This follow-up reviewed eight advisories and registered two steps for the optional extension. The daily ledger retains the earlier offline run.

The gate creates a minimal application with `--with trusted-proxy` in `pack.proxy.scaffold`. It runs the installed [proxy tests](../../extensions/trusted-proxy/extension_proxy_tests.blood) as `api8.trusted-proxy`. Four initial tests failed on missing address information, oversized fields, host syntax and network configuration. A fifth exposed ambiguous parameter parsing in a follow-up check. Direct peer precedence and address-family separation already worked.

Only the real transport peer can establish trust. The proxy extension now requires an address from a trusted gateway before accepting forwarded metadata. Both formats use the same hop limit. The [Forwarded syntax](https://www.rfc-editor.org/rfc/rfc7239.html#section-4) permits quoting. Bloodline supports quoted addresses but rejects quoted separators and escapes so its field boundaries stay unambiguous. The tests use socket address fixtures and HTTP requests. Deployments still need to verify the gateway's header replacement policy.

| Upstream advisory | Affected versions and fix | Bloodline decision | Cause | Regression |
|---|---|---|---|---|
| [Traefik CVE-2024-45410](https://github.com/advisories/GHSA-62c8-mh53-4cqv) | Before 2.11.9 and 3.0.0-beta3 to before 3.1.3, fixed in 2.11.9 and 3.1.3 | Proxy-managed headers could disappear. Deny a trusted connection missing its forwarded address. | Authority | api8.trusted-proxy |
| [Oak CVE-2025-55152](https://github.com/advisories/GHSA-r3v7-pc4g-7xp9) | npm @oakserver/oak through 14.1.0, no patched version listed | Pattern matching on forwarding headers consumed excessive time. Bound each selected span before copying and scan bytes directly. | Budget | api8.trusted-proxy |
| [Astro CVE-2025-64525](https://github.com/advisories/GHSA-hr2q-hp5q-x767) | 2.16.0 to before 5.15.5, fixed in 5.15.5 | Forwarded URL components changed URL interpretation. Limit schemes to HTTP and HTTPS and check addresses and ports before returning the host. | Identity | api8.trusted-proxy |
| [Traefik CVE-2026-29054](https://github.com/advisories/GHSA-92mv-8f8w-wq52) | 2.11.9–2.11.37 and 3.1.3–3.6.8, fixed in 2.11.38 and 3.6.9 | Case differences affected gateway-managed fields. Use case-insensitive header lookup and reject duplicate fields regardless of spelling. | Identity | api8.trusted-proxy |
| [Fastify CVE-2026-3635](https://github.com/advisories/GHSA-444r-cwp2-x5xf) | Through 5.8.2, fixed in 5.8.3 | Host and scheme trust differed from address trust. Direct peers cannot override any of the three via forwarding headers. | Authority | api8.trusted-proxy |
| [Fastify CVE-2026-16732](https://github.com/advisories/GHSA-3m5p-2c4r-xxw2) | 5.8.3 to before 5.12.1, fixed in 5.12.1 | Trust based only on distance admitted other peers. Require a matching network before walking the bounded chain. | Authority | api8.trusted-proxy |
| [proxy-addr CVE-2026-90711](https://github.com/advisories/GHSA-jqcg-44mw-7w3h) | 1.1.0 to before 2.0.8, fixed in 2.0.8 | IPv4-mapped network handling could expand trust. Keep address families distinct and refuse non-base CIDRs. | Authority | api8.trusted-proxy |
| [Echo CVE-2026-118657](https://github.com/advisories/GHSA-2ffq-g2xg-c22p) | v4 before 4.16.0 and v5 before 5.4.0, fixed in those releases | Unverified scheme hints affected HTTPS decisions. Use the transport TLS flag for direct requests. | Authority | api8.trusted-proxy |

### Single-field JSON binding, 2024–2026

On 31 December 2026, Blood 0.0.28 passed all 1,118 uncached workspace tests. The security gate passed 51/51 steps in 68 seconds, including the live advisory feed. Peak output was 21,099 bytes. This pass reviewed three advisories and added one step, `api3.uint-fields`. The daily ledger retains the earlier offline run.

Spring Framework's DataBinder advisories illustrate the cost of interpreting property names in multiple ways. Bloodline 0.5.0 already compared decoded JSON names exactly and rejected duplicates. Its unsigned field helper passed only the selected number as a typed argument, but the handler could still read undeclared fields from the original request. These are upstream examples, not claims of equivalent Spring behavior in Bloodline.

| Spring advisory | Affected versions → fixes | Binding rule | Cause | Regression |
|---|---|---|---|---|
| [CVE-2024-38820](https://spring.io/security/cve-2024-38820/) | 6.1.0–13 → 6.1.14, 6.0.0–24 → 6.0.25, 5.3.19–40 → 5.3.41, 5.2.21–25.RELEASE → 5.2.26.RELEASE | Locale-sensitive comparisons changed which fields a denylist protected. Match decoded names exactly. | Identity | api3.uint-fields |
| [CVE-2025-22233](https://spring.io/security/cve-2025-22233/) | 6.2.0–6 → 6.2.7, 6.1.0–19 → 6.1.20, 6.0.0–27 → 6.0.28, 5.3.19–42 → 5.3.43, 5.2.21–25.RELEASE → 5.2.26.RELEASE | Locale-independent comparison still left gaps in exclusion rules. Admit only the declared field. | Identity | api3.uint-fields |
| [CVE-2026-59374](https://spring.io/security/cve-2026-59374/) | 7.0.0–10 → 7.0.11 or 7.0.10.1, 6.2.0–20 → 6.2.21, 6.1.0–29 → 6.1.30, 6.0.0–32 → 6.0.33, 5.3.0–50 → 5.3.51, through 5.2.26.RELEASE → 5.2.27.RELEASE | Indexed property paths could escape binding rules. Treat the key as a literal name and accept only an unsigned integer. | Identity | api3.uint-fields |

Before this change both `post_uint` and chained `validate` returned 201 with an extra member. The [field tests](../../bloodline/validation/field_faults_tests.blood) require 422 with a generic body and accept an exact decoded name. The [schema tests](../../bloodline/contracts/schema_metadata_tests.blood) check that OpenAPI closes the object by default and uses `allOf` when a route also specifies an input shape. The [projection tests](../../bloodline/validation/json_boundary_tests.blood) retain depth, Unicode and duplicate checks when a caller explicitly permits extra members.

### Header identity and typed routes, 2024–2026

On 31 December 2026, Blood 0.0.28 passed all 1,120 uncached workspace tests. The security gate passed 52/52 steps in 89 seconds, including the live advisory feed. Peak output was 21,099 bytes. This pass reviewed four advisories and added `api3.typed-bindings`. The daily ledger retains the earlier offline measurement.

Bloodline 0.5.0 already refused repeated header values. This pass applies the [HTTP field name rule](https://www.rfc-editor.org/rfc/rfc9110.html#section-5.1) when declaring a source, selecting its validation rule and finding the checked value. Only ASCII case varies. Punctuation, query names, path names and model fields keep their original identity.

| Advisory | Affected versions → fixes | Lesson for Bloodline | Cause | Regression |
|---|---|---|---|---|
| [Traefik CVE-2024-45410](https://github.com/traefik/traefik/security/advisories/GHSA-62c8-mh53-4cqv) | v1 through 1.7.34, no v1 fix listed. v2 through 2.11.8 → 2.11.9, v3 through 3.1.2 → 3.1.3 | Connection processing could remove proxy-managed fields. The gateway owns forwarding. Typed binding must refuse a missing required header even when a cached entry reports absence. | Authority | api3.typed-bindings |
| [OAuth2 Proxy CVE-2025-64484](https://github.com/advisories/GHSA-vjrc-mh2v-45x6) | Before 7.13.0 → 7.13.0 | Components disagreed on punctuation in field names. Keep underscores and hyphens distinct. | Identity | api3.typed-bindings |
| [Traefik CVE-2026-29054](https://github.com/traefik/traefik/security/advisories/GHSA-92mv-8f8w-wq52) | 2.11.9–2.11.37 → 2.11.38, 3.1.3–3.6.8 → 3.6.9 | Case-sensitive checks left gaps in the earlier fix. Use the same identity for registration and lookup. | Identity | api3.typed-bindings |
| [Fastify CVE-2026-107832](https://github.com/fastify/fastify/security/advisories/GHSA-389g-gv7q-r4x8) | 5.12.2 to before 5.12.6 → 5.12.6 | Schema constraints and header lookup used different casing. Bind a typed slot to its existing argument and retain its bounds in OpenAPI. | Identity | api3.typed-bindings |
| [Fastify CVE-2026-84428](https://github.com/fastify/fastify/security/advisories/GHSA-9q9j-q6p8-xq58) | Before 5.12.2 → 5.12.2 | Nested rules interpreted header names differently. Use the same comparison for typed slots and their declared arguments. | Identity | api3.typed-bindings |
| [Fastify CVE-2026-147708](https://github.com/fastify/fastify/security/advisories/GHSA-5qj4-j8jg-phhx) | Before 5.12.9 → 5.12.9 | A registered schema could replace the normalized one. Check the final mounted route for one rule per source before dispatch. Bloodline has no external schema registry. | Identity | api3.argument-policy |

The [typed binding tests](../../bloodline/validation/typed_tests.blood) went from 19/23 to 23/23 on Blood 0.0.28. Two conflicting route definitions previously registered, a differently capitalized header missed its planned position and a standalone binding could read one header twice. The tests also cover explicit aliases and a valid mixed-case request. The [mount operation](../../bloodline/routing/groups.blood) retains the child policy so registration checks survive nesting.

### Multipart field identity, 2024–2026

On 31 December 2026, Blood 0.0.28 passed all 1,123 uncached workspace tests. The security gate passed 53/53 steps in 76 seconds, including the live advisory feed. Peak output was 21,099 bytes. This review covered four advisories and added `api3.form-projection`. The daily ledger keeps the earlier offline measurement.

Bloodline 0.5.0 stores text and files separately. The [multipart parser](../../bloodline/http/multipart.blood) now rejects a name present in both collections. This keeps the meaning of the field independent of the accessor and part order. Repeated files remain valid within the configured limits.

| Advisory | Affected versions → fixes | Decision | Cause | Regression |
|---|---|---|---|---|
| [Starlette CVE-2024-47874](https://github.com/Kludex/starlette/security/advisories/GHSA-f96h-pmfr-66vw) | The maintainer lists versions before 0.39.2. The [GitHub database](https://github.com/advisories/GHSA-f96h-pmfr-66vw) lists versions before 0.40.0. Both identify 0.40.0 as patched. | Text parts could grow without a field limit. Keep the independent 8 KiB default and test the exact byte boundary. | Budget | api3.upload-names |
| [Rack CVE-2025-61771](https://github.com/rack/rack/security/advisories/GHSA-w9pc-fmgc-vxvw) | Before 2.2.19, 3.1.0–3.1.16 and 3.2.0–3.2.1 → 2.2.19, 3.1.17 and 3.2.2 | Buffered text needs its own budget even on routes accepting larger files. | Budget | api3.upload-names |
| [@hapi/content CVE-2026-44974](https://github.com/hapijs/content/security/advisories/GHSA-36hh-x5p5-jgc8) | Before 6.0.2 → 6.0.2 | Parsers selected different occurrences of repeated parameters. Retain duplicate filename rejection and check repeated name and boundary parameters. | Identity | api3.upload-names |
| [Laravel CVE-2026-142641](https://github.com/laravel/framework/security/advisories/GHSA-hxc4-wvjf-r59p) | Before 12.73.0 and 13.0.0–13.42.x → 12.73.0 and 13.43.0 | An empty field could hide an upload from validation. Reject mixed kinds before the handler receives the form. | Identity | api3.upload-names |

The [upload tests](../../bloodline/http/uploads/upload_tests.blood) exercise both part orders and the generic 422 response. The [form tests](../../bloodline/validation/business_input_tests.blood) cover direct text reads and typed decoding of manually assembled forms. Each suite had one failing case before the fix. The text-size limit already held.

### Upload limits before buffering, 2024–2026

On 31 December 2026, Blood 0.0.28 passed all 1,124 uncached workspace tests. The security gate passed 55/55 steps in 60 seconds, including the live advisory feed. Peak output was 21,099 bytes. This review covered four CVEs and added `pack.uploads.scaffold` and `api4.image-inspection`. The daily ledger keeps the earlier offline measurement.

Bloodline 0.5.0 now registers the [upload rule](../../bloodline/http/uploads/files.blood) with a total byte ceiling derived from the parser limits. Each part needs at most 8,192 header bytes plus 80 bytes for the boundary and delimiters. The closing line adds at most 76 bytes. The router retains any smaller route or feature cap. The parser still checks individual files and text fields.

The [live upload check](../integration/files.blood) sends only headers for 105,999,999 bytes. This fits the sample listener's 106,000,000 byte cap but exceeds the derived 105,787,932 byte route budget. Before the change the client timed out waiting for a response. Now it receives HTTP 413 without sending the body. The [registration tests](../../bloodline/http/uploads/upload_tests.blood) also cover a tighter route limit, invalid budgets and image policies.

| Advisory | Affected versions → fixes | Decision | Cause | Regression |
|---|---|---|---|---|
| [python-multipart CVE-2024-53981](https://github.com/Kludex/python-multipart/security/advisories/GHSA-59g5-xgcq-4qw3) | Before 0.0.18 → 0.0.18 | Skipping arbitrary bytes around boundaries consumed work. Keep exact opening and closing delimiters so framing has a finite cost. | Budget | api3.upload-names |
| [Apache Tomcat CVE-2025-48988](https://tomcat.apache.org/security-10.html#Fixed_in_Apache_Tomcat_10.1.42) | [Affected branches](https://github.com/advisories/GHSA-h3gc-qfqq-6h8f) include 11.0.0-M1–11.0.7, 10.1.0-M1–10.1.41 and 9.0.0.M1–9.0.105 → 11.0.8, 10.1.42 and 9.0.106. EOL 8.5.0–8.5.100 also affected. | Part headers carry a memory cost beyond field values. Budget them explicitly and retain the separate part count. | Budget | api8.media-declarations |
| [image-size CVE-2025-71319](https://github.com/advisories/GHSA-m5qc-5hw7-8vg7) | 1.1.0 to before 1.2.1 and 2.0.0 to before 2.0.2 → 1.2.1 and 2.0.2 | A format parser could stop advancing. Restrict image routes to the two supported inspectors and run the [image tests](../../extensions/image-validation/image_tests.blood) in a fresh uploads starter. | Budget | api4.image-inspection |
| [Multer CVE-2026-77063](https://github.com/expressjs/multer/security/advisories/GHSA-qvfw-j98x-7q72) | Before 2.3.0 → 2.3.0 | Asynchronous filter timing could lose a file limit. Enforce the total at admission and individual limits before application handling. | Budget | api3.upload-names |

### Upload failures and image inspection, 2024–2026

On 31 December 2026, Blood 0.0.28 passed all 1,127 uncached workspace tests. The security gate passed 56/56 steps in 87 seconds, including the live advisory feed. Peak output was 21,099 bytes. This review covered five CVEs and added `api4.upload-decoder`. The daily ledger retains its earlier offline measurement.

The [decoder tests](../../bloodline/http/uploads/decoder_tests.blood) went from 0/3 to 3/3. The generic readers refuse declared image uploads. Failed feeds clear their output and close the stream. Finishing a stream also closes it, including an incomplete one. Only an optional CRLF may follow the closing boundary. The [image extension](../../extensions/image-validation/route.blood) now exposes an image part's size for quota checks and verifies content before returning bytes.

| Advisory | Affected versions → fixes | Framework decision | Cause | Regression |
|---|---|---|---|---|
| [aiohttp CVE-2024-30251](https://github.com/advisories/GHSA-5m98-qgg9-wh84) | Before 3.9.4 → 3.9.4 | Malformed multipart input could prevent parser progress. Stop on the first error and refuse subsequent feeds. | Completion | api4.upload-decoder |
| [Multer CVE-2025-47935](https://github.com/expressjs/multer/security/advisories/GHSA-44fp-w29j-9vj5) | Before 2.0.0 → 2.0.0 | An upstream error left streams open. The decoder now closes on error. Its caller owns socket cleanup. | Completion | api4.upload-decoder |
| [Multer CVE-2026-5038](https://github.com/expressjs/multer/security/advisories/GHSA-3p4h-7m6x-2hcm) | 2.0.0-alpha.1 to before 2.2.0 and 3.0.0-alpha.1 → 2.2.0 and 3.0.0-alpha.2 | Aborted uploads could leave partial files. Keep the existing [storage abort path](../../extensions/file-storage/receive.blood) and [disconnect checks](../integration/store.blood). | Completion | pack.storage-root |
| [Multer CVE-2026-77037](https://github.com/advisories/GHSA-qfvm-cv95-jqjf) | 2.2.0 → 2.3.0 | Truncation left descriptors open. Refuse completion after an error and release pending storage on failure. | Completion | pack.storage-root |
| [CodeIgniter CVE-2026-63223](https://github.com/advisories/GHSA-mmj4-63m4-r6h5) | Before 4.7.4 → 4.7.4 | Image validation alone did not make client filenames safe. Retain generated storage keys and require inspection for declared images. | Authority | pack.storage-root |

These rules govern Bloodline's multipart readers. Applications using raw request bytes or treating generic binary data as images need format-specific checks. Streaming clients that stage earlier chunks must abort their own destination if they do not use `Storage.receive`.

### Skill effectiveness ledger

`blood run tools/skill_effectiveness.blood` reads [skill-regression.jsonl](skill-regression.jsonl), one validated
record per `/security-regression` sweep: advisories reviewed, classes that already had a named case, cases added,
findings that did not survive reading the code, and the gate's steps, passes, seconds and peak step bytes. It exists
so a skill that stops producing findings, or starts producing churn, is measured instead of assumed.

| Mode | Behavior |
|---|---|
| no option | Print the ledger, the trend and every signal. Exit zero. |
| `--gate` | Exit one when the sweep is unmeasured, or when a recorded red step has no lane declared untested. This is the `gate.skill-ledger` step. |
| `--record` | Append today's row. Refuses a duplicate or non-ascending day, a missing field, an oversized count or a note with a quote or a break. |
| `--self-test` | Check the validators and the signal rules in memory. Touches no file; run by `sh tests/tools.sh`. |

Two signals block: `unmeasured` and `gate-red`. The rest are effectiveness signals for whoever owns the skill —
`short`, `idle`, `noisy`, `churn`, `stale`, `bytes-growth`, `slow-growth` — so a day that honestly found nothing
stays green while a day nobody recorded does not. `--untested=NAME` states which lane did not run; a lane that did
not run is never reported as passed, and `--steps`/`--passed` count only the scope that actually ran.

Caps are fixed at 256 KiB of ledger, 400 rows, 2 KiB per row, 160 bytes of note and counts under 1,000,000. A
malformed row refuses the whole read instead of being skipped, and an older row is never edited to improve a trend.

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
| API2 Authentication | [Cookie scope tests](../../bloodline/security/cookie_scope_tests.blood) check exact names, reserved prefixes, path validity and byte limits. [Cookie tests](../../bloodline/security/cookie_tests.blood) require no-store after credential input or cookie output, even on a public route. [Session tests](../../bloodline/security/session_tests.blood) cover expiration, cookie scope, CSRF and path forms — a rewritten target such as `/login/`, `/./login` or `/logi%6e` gets the answer an unknown route gets, and an encoded separator is refused before routing; [the email-code pack](../../extensions/auth/src/identity/backend_tests.blood) signs in a declared trusted origin on that one rule and refuses an undeclared one | Verify credentials, handle revocation, protect keys and require TLS |
| API3 Property authorization | [Contract composition](../../bloodline/contracts/composition_tests.blood) and [shape declarations](../../bloodline/contracts/shape_tests.blood) enforce one rule per source. [Route registration](../../bloodline/routing/argument_policy_tests.blood) checks identities and bounds before listening. [Form decoding](../../bloodline/validation/business_input_tests.blood) rejects names shared by text and files. [Typed bindings](../../bloodline/validation/typed_tests.blood) require a unique header source. [Single-field routes](../../bloodline/validation/field_faults_tests.blood) reject extra properties by default. [JSON boundary tests](../../bloodline/validation/json_boundary_tests.blood) check complete documents, including extra members. [Write allowlist](../../bloodline/security/security_policy_tests.blood), [contract checks](../../bloodline/contract_tests.blood), the [stored upload name policy](../../bloodline/http/uploads/upload_tests.blood) that reject hidden, device-shaped and separator-bearing names, and [an unsafe download disposition refused before the reply starts](../../bloodline/http/download_tests.blood) | Declare closed shapes and authorize sensitive fields separately |
| API4 Resource consumption | [Layered limits](../../bloodline/routing/chains/chain_tests.blood) preserve the tightest body cap. [Upload decoders](../../bloodline/http/uploads/decoder_tests.blood) stop on error. [Upload budgets](../../bloodline/http/uploads/upload_tests.blood) apply before buffering. [Image checks](../../extensions/image-validation/image_tests.blood) enforce pixel limits. [Query and form budgets](../../bloodline/validation/parameter_budget_tests.blood) bound bytes and fields before decoding. [Concurrency](../../bloodline/runtime/limits/backpressure_tests.blood), [budgets](../../bloodline/runtime/limits/budget_tests.blood) and [limits](../../bloodline/security/protection_tests.blood); [an Accept header over its line, entry or value bounds](../../bloodline/http/negotiation_tests.blood) is refused rather than parsed further; [a mistyped storage root is refused](../../extensions/file-storage/storage_tests.blood) instead of minted empty | Enable appropriate limits and bound connections, uploads, downstream work and costs |
| API5 Function authorization | [Fault mapping and response hooks](../../bloodline/http/responses/fault_override_tests.blood) cannot promote refusals. [Reader and editor roles](../../bloodline/security/security_policy_tests.blood) and [a guarded route answered by the same policy for HEAD as for GET](../../bloodline/routing/chains/chain_tests.blood) | Supply real role and permission policy |
| API6 Sensitive flows | [Quota](../../bloodline/security/protection_tests.blood) and [replay](../../bloodline/commands/replay_tests.blood) primitives | Define business limits and coordinate across instances with durable state |
| API7 Server-side request forgery | [Trace propagation](../../bloodline/observability/propagation_tests.blood) clears copied W3C metadata. [Collector checks](../contracts/otlp_test.blood) verify redacted diagnostics and redirect refusal | Restrict outbound destinations, DNS, redirects and network access separately |
| API8 Configuration | [Trusted proxy tests](../../extensions/trusted-proxy/extension_proxy_tests.blood) verify peer trust, addressing and forwarding limits. [Media declarations](../../bloodline/http/media_tests.blood) check body codings, type parameters and multipart boundaries. [Conditional replies](../../bloodline/http/conditional_tests.blood) fail closed on incomplete cache metadata. [CORS](../../bloodline/security/origin_tests.blood) retains existing Vary fields. [Origin policy](../../bloodline/security/origin_policy_tests.blood) limits grants and refuses ambiguous preflights before dispatch. [Strict registration](../../bloodline/validation/strict_tests.blood) checks public declarations, body caps, documentation and writes; [the reference sample contract](../../examples/sample/features/users_contract_tests.blood) rejects undeclared fields and [the policy gate](../verify.sh) fails an undeclared documentation route | Select strict registration and enforce edge protections on transport failures |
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

The [upstream Blood notices](https://github.com/anomalyco/blood/security/advisories) contained 28 published records on 31 December 2026 UTC: 14 high, 10 medium and 4 low severity. One lists 0.0.20 as patched, one 0.0.21, seven 0.0.23, sixteen 0.0.24 and three 0.0.27. Every affected range ends at 0.0.26 or earlier, so none covers the pinned compiler. The review snapshot pins Blood 0.0.28. The workspace now includes the local `bloodline_core` package, which declares no dependencies. The capability grants are unchanged. None of these records supplied a CVE identifier. The [review snapshot](blood-review.json) records each GHSA ID and modification timestamp.

- [GHSA-28cp-gxh2-gvj6](https://github.com/anomalyco/blood/security/advisories/GHSA-28cp-gxh2-gvj6)
- [GHSA-2ffq-69vr-p8v3](https://github.com/anomalyco/blood/security/advisories/GHSA-2ffq-69vr-p8v3)
- [GHSA-2vp4-jg9f-vfq2](https://github.com/anomalyco/blood/security/advisories/GHSA-2vp4-jg9f-vfq2)
- [GHSA-3fm7-8g2x-5g6g](https://github.com/anomalyco/blood/security/advisories/GHSA-3fm7-8g2x-5g6g)
- [GHSA-3ggx-cj5h-9c35](https://github.com/anomalyco/blood/security/advisories/GHSA-3ggx-cj5h-9c35)
- [GHSA-43mg-34j6-59rp](https://github.com/anomalyco/blood/security/advisories/GHSA-43mg-34j6-59rp)
- [GHSA-5c84-6vj8-qpg2](https://github.com/anomalyco/blood/security/advisories/GHSA-5c84-6vj8-qpg2)
- [GHSA-6hgx-547f-566m](https://github.com/anomalyco/blood/security/advisories/GHSA-6hgx-547f-566m)
- [GHSA-6hmg-c4g4-8mvr](https://github.com/anomalyco/blood/security/advisories/GHSA-6hmg-c4g4-8mvr)
- [GHSA-7v7q-6j9q-867j](https://github.com/anomalyco/blood/security/advisories/GHSA-7v7q-6j9q-867j)
- [GHSA-8f2p-m5hr-pj66](https://github.com/anomalyco/blood/security/advisories/GHSA-8f2p-m5hr-pj66)
- [GHSA-8rpm-297q-vcrf](https://github.com/anomalyco/blood/security/advisories/GHSA-8rpm-297q-vcrf)
- [GHSA-cjp6-mwgm-9966](https://github.com/anomalyco/blood/security/advisories/GHSA-cjp6-mwgm-9966)
- [GHSA-fpr7-g92f-9774](https://github.com/anomalyco/blood/security/advisories/GHSA-fpr7-g92f-9774)
- [GHSA-g3q9-9p8c-499c](https://github.com/anomalyco/blood/security/advisories/GHSA-g3q9-9p8c-499c)
- [GHSA-g723-4jff-ghcv](https://github.com/anomalyco/blood/security/advisories/GHSA-g723-4jff-ghcv)
- [GHSA-grfh-x6xf-757m](https://github.com/anomalyco/blood/security/advisories/GHSA-grfh-x6xf-757m)
- [GHSA-hfm9-25p7-gm9h](https://github.com/anomalyco/blood/security/advisories/GHSA-hfm9-25p7-gm9h)
- [GHSA-hx98-jqvw-jc2w](https://github.com/anomalyco/blood/security/advisories/GHSA-hx98-jqvw-jc2w)
- [GHSA-jg86-mxm3-g2xj](https://github.com/anomalyco/blood/security/advisories/GHSA-jg86-mxm3-g2xj)
- [GHSA-p33w-9c3h-p5cv](https://github.com/anomalyco/blood/security/advisories/GHSA-p33w-9c3h-p5cv)
- [GHSA-qr67-7929-7m6v](https://github.com/anomalyco/blood/security/advisories/GHSA-qr67-7929-7m6v)
- [GHSA-rwhq-j9vj-42q8](https://github.com/anomalyco/blood/security/advisories/GHSA-rwhq-j9vj-42q8)
- [GHSA-vxf9-xjvc-7xfx](https://github.com/anomalyco/blood/security/advisories/GHSA-vxf9-xjvc-7xfx)
- [GHSA-wgh9-v49f-7gq7](https://github.com/anomalyco/blood/security/advisories/GHSA-wgh9-v49f-7gq7)
- [GHSA-xh9g-vrx9-f333](https://github.com/anomalyco/blood/security/advisories/GHSA-xh9g-vrx9-f333)
- [GHSA-xmp2-4vp4-q4ch](https://github.com/anomalyco/blood/security/advisories/GHSA-xmp2-4vp4-q4ch)
- [GHSA-xwp3-m7f9-496g](https://github.com/anomalyco/blood/security/advisories/GHSA-xwp3-m7f9-496g)

The verify workflow checks the installed compiler version and exact content of the library manifest, workspace and lockfile. The scheduled workflow compares the public feed weekly. The live command fails on an unreadable, empty or possibly truncated feed or a changed notice set. On a change, review the vendor's scope and patched releases, update affected dependencies, run the regression suite and update the reviewed metadata in the same reviewed change. Do not automatically accept a changed snapshot.

Coverage is limited to this upstream feed and pinned inputs. It excludes undisclosed issues, independent CVE sources, operating system and container packages, peer fixture dependencies and downstream application dependencies. The compiler version check cannot authenticate the compiler binary. Production release qualification requires separate platform and supply-chain controls.
