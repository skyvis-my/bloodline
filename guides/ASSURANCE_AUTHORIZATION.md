# Authorization assurance

Run the authorization assurance tool from the application workspace with Blood
0.0.26. Set `BLOODLINE_ROOT` to the framework checkout. Provide the current
successful `bloodline-policy/1` JSON report from
[`tools/policy.blood`](../tools/policy.blood).

```sh
blood run "$BLOODLINE_ROOT/tools/assurance/authorization.blood" -- scaffold policy.json > authorization-plan.json
blood run assurance/authorization.blood -- authorization-plan.json > authorization-results.json
blood run "$BLOODLINE_ROOT/tools/assurance/authorization.blood" -- check policy.json authorization-results.json
```

The workspace owns `assurance/authorization.blood`. Its runner reads the plan
file, starts or connects to an isolated application fixture, exercises the
normal HTTP entry point, and writes one results document to stdout. Write
diagnostics to stderr. Use fixture accounts and disposable resources that let
the runner distinguish permission, resource scope, and dependency failures.

## Plan

The scaffold emits a JSON object with `schema_version` set to `1` and a
`cases` array. Each case contains `method`, `path`, `scenario`,
`expected_statuses`, `require_no_disclosure`, and `require_unchanged`.
The method and path identify the operation exactly as listed in the policy
report. The path may be a template. Each documented alias has its own entries.

| Scenario | Fixture and expected HTTP response |
| --- | --- |
| `allow` | An authorized principal uses a valid resource and request. Accept any 2xx status, represented by an empty `expected_statuses` array. |
| `anonymous` | Omit credentials. Expect 401 or 403. |
| `wrong_permission` | Authenticate with a principal that can access the fixture resource but lacks permission for this operation. Expect 403. |
| `wrong_resource` | Authenticate with a principal allowed to perform the action on a different resource, then target an existing resource outside its permitted scope. Expect 403 or 404. |
| `permission_unavailable` | Make the permission dependency fail for a principal and valid request that would otherwise succeed. Expect 403 or 503. |

Use request data that would reach the authorization decision for each denial.
Inspect the response for protected fields or other disclosure, including when
an inaccessible resource is concealed with a 404. For methods that can change
state, observe relevant durable state and effects before and after each denial
or outage. Check the effects the operation can produce, such as database
changes, queued jobs, outbox entries, and messages. Use equivalent starting
fixtures across cases so an earlier successful operation cannot mask a later
effect.

## Results

Report `schema_version: 1`, `started_at` and `finished_at` as integer Unix
seconds, and a `cases` array. Report each planned case once with its original
`method`, `path`, and `scenario` and its observed integer HTTP `status`.
Include `no_disclosure: true` only when the response check passes, and
`unchanged: true` only when the required state and effects match the
before-request observations. The checker requires each flag whenever its
corresponding plan field is true. The runner may omit flags that are unnecessary
for the case.

Run the checker within 15 minutes of starting the runner. It rejects
incomplete, duplicated, unexpected, stale, or failing observations. It returns
zero only if every planned case matches the current policy report and its
assertions pass. Exit code 1 indicates an input or evidence failure. Exit code
2 indicates invalid command usage. A report must contain at least one guarded
operation to run this check successfully.

The checker validates the evidence supplied by the workspace runner. The
runner supplies the concrete identities, request data, dependency fault, and
observations. Keep the runner alongside the application and execute it against
the build under review.
