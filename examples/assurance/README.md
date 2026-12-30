# Authorization runner for the REST starter

This opt-in runner reads an [authorization assurance plan](../../guides/ASSURANCE_AUTHORIZATION.md) and reports observations from the generated REST application's in-process HTTP routes. It uses the starter's default deny verifier for the anonymous request and injects fixture members at the same verifier boundary for the two ownership checks. It needs no listener, credentials, or external services.

From the Bloodline checkout, generate a disposable workspace and copy in the runner. Use Blood 0.0.26.

```sh
export BLOODLINE_ROOT="$PWD"
work=$(mktemp -d)
./bloodline-cli new "$work/rest" --starter rest
cp examples/assurance/authorization.blood.in "$work/rest/api/authorization.blood"
cd "$work/rest"
blood pkg fetch
blood run api.contract.main > openapi.json
blood run "$BLOODLINE_ROOT/tools/policy.blood" -- \
  --allowlist "$BLOODLINE_ROOT/tests/starter-public.txt" \
  --openapi openapi.json > policy.json
blood run "$BLOODLINE_ROOT/tools/assurance/authorization.blood" -- \
  scaffold policy.json > authorization-plan.json
blood run api.authorization.main -- authorization-plan.json > authorization-results.json
blood run "$BLOODLINE_ROOT/tools/assurance/authorization.blood" -- \
  check policy.json authorization-results.json
```

The default starter produces three observations. The owner gets HTTP 200 with the exact preview draft. The anonymous caller and the owner of a different project both get HTTP 403. The runner compares the denial body to the complete generic error envelope and checks the cache and content-type protection headers, redirects, and cookies. The runner also verifies that the second project returns a valid preview to its owner before attempting the cross-project request.

Expect the final checker to exit 1. The response-only preview has no durable state or effects to measure, so the runner omits `unchanged`. It records the separate operation permission and permission dependency outage cases under `blocked` because the starter models project membership alone. A successful runner exit means it wrote observations, including any blocked cases.

For an application-specific runner, replace the fixture identities and request payloads, exercise the application's operation permission and dependency failure paths, and add before-and-after observations for protected state and side effects. Keep the plan's method, path template, and scenario in each results row.
