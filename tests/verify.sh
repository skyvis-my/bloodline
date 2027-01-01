#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
root=$PWD
export BLOODLINE_ROOT="$root"
tmp="$PWD/bin/.verify"
if ! mkdir "$tmp" 2>/dev/null; then tmp=$(mktemp -d); fi
trap 'rm -rf "$tmp"' EXIT
blood pkg fetch
export BLOOD_TEST_COHORT=1

root_checks() {
    blood test
    blood check
    blood lint
    blood build sample.main --release -o "$tmp/server"
    blood build sample.inventory.main -o "$tmp/routes"
    "$tmp/routes" > "$tmp/actual"
    diff -u tests/routes.txt "$tmp/actual"
    blood build sample.contract.main -o "$tmp/contract"
    "$tmp/contract" >"$tmp/sample.json"
    blood run tools/policy.blood -- --allowlist tests/public-allowlist.txt --openapi "$tmp/sample.json"
    blood run tools/check.blood -- "$tmp/sample.json" --strict --allowlist tests/public-allowlist.txt --json
    blood build sample.managed.main --dev -o "$tmp/managed"
    blood run tests/runtime/managed.blood -- "$tmp/managed"
    blood run tests/runtime/graceful.blood -- "$tmp/managed"
    blood build sample.business.main --dev -o "$tmp/business"
    (cd tests/integration && blood run integration.business.main -- "$tmp/business")
    blood build sample.buffered.main --dev -o "$tmp/buffered"
    blood run tests/runtime/buffered.blood -- "$tmp/buffered"
    blood build sample.files.main --dev -o "$tmp/files"
    blood build sample.stream_files.main --dev -o "$tmp/stream-files"
    ./bloodline-cli new "$tmp/file-storage" --template minimal --with file-storage
    cp extensions/file-storage/example/main.in "$tmp/file-storage/api/worker.blood"
    output="$tmp/store-files"
    (cd "$tmp/file-storage" && blood build api.worker.main --dev -o "$output")
    (cd tests/integration && blood run integration.files.main -- "$tmp/files" "$tmp/stream-files")
    (cd tests/integration && blood run integration.store.main -- "$tmp/store-files")
    blood build sample.concurrent.main --dev -o "$tmp/concurrent"
    (cd tests/integration && blood run integration.parallel_uploads.main -- "$tmp/concurrent")
}

negative() {
    mkdir "$tmp/negative"
    mkdir "$tmp/negative/examples"
    cp -R examples/sample examples/plain "$tmp/negative/examples/"
    cp -R bloodline workspace.blood package.lock "$tmp/negative/"
    if [ -d bloodline_core ]; then cp -R bloodline_core "$tmp/negative/"; fi
    for fixture in missing_service_contract access_wrong_level no_guard wrong_context unfinished sensitive_json sensitive_display sealed_session sealed_verdict sealed_quota; do
        cp "tests/invalid/$fixture.blood.invalid" "$tmp/negative/examples/sample/negative.blood"
        if (cd "$tmp/negative" && blood check) >"$tmp/log" 2>&1; then
            echo "Expected $fixture to fail compilation" >&2
            exit 1
        fi
        case "$fixture" in
            missing_service_contract) patterns="argument_arity_mismatch service_route" ;;
            access_wrong_level) patterns="type_mismatch Node Level" ;;
            unfinished) patterns="linear_not_consumed pending" ;;
            sensitive_json) patterns="type_argument std.json.encode Discard linear" ;;
            sensitive_display) patterns="trait_impl std.Show" ;;
            sealed_session) patterns="privacy_violation sealed Session" ;;
            sealed_verdict) patterns="privacy_violation sealed Verdict" ;;
            sealed_quota) patterns="privacy_violation sealed Subject Limits" ;;
            *) patterns="type_mismatch Member Public" ;;
        esac
        for pattern in negative.blood $patterns; do
            grep -q "$pattern" "$tmp/log" || { cat "$tmp/log"; exit 1; }
        done
        echo "Rejected $fixture as expected"
    done
}

starter() {
    blood run tools/skills/bloodline/scripts/new.blood -- "$tmp/starter"
    cd "$tmp/starter"
    blood pkg fetch
    blood test api
    blood check
    blood lint
    blood build api.contract.main -o "$tmp/starter-contract"
    "$tmp/starter-contract" >"$tmp/starter.json"
    blood run "$root/tools/policy.blood" -- --allowlist "$root/tests/starter-public.txt" --openapi "$tmp/starter.json"
    blood build api.main --release -o "$tmp/starter-server"
}

extensions() { blood run tests/cli/extensions_test.blood; }

contract() {
    blood run bench/dx/features/contracts.blood -- --report tests/security/peers >"$tmp/report.md"
    diff -u tests/security/peers/report.md "$tmp/report.md"
    reject_report() {
        if blood run bench/dx/features/contracts.blood -- --report "$tmp" >/dev/null; then
            echo "Report accepted $1" >&2
            exit 1
        fi
    }
    sed '1s/"status":200/"status":500/' tests/security/peers/contracts.jsonl >"$tmp/contracts.jsonl"
    reject_report "a stale verdict"
    sed '1p;2d' tests/security/peers/contracts.jsonl >"$tmp/contracts.jsonl"
    reject_report "a duplicate replacing a missing observation"
    sed '/"name":"bloodline","case":"wrong media"/s/"required":true/"required":false/' tests/security/peers/contracts.jsonl >"$tmp/contracts.jsonl"
    reject_report "a peer policy exemption on Bloodline"
    sh bench/dx/features/run.sh "$tmp/check" --bloodline-only
}

pids=""
for lane in starter root_checks negative contract extensions; do
    (set -e; "$lane") >"$tmp/$lane.log" 2>&1 &
    pids="$pids $!"
done
status=0
for pid in $pids; do
    wait "$pid" || status=1
done
# Serial: this gate builds workspace targets, so it runs after the parallel lanes finish.
echo "--- security"
blood run tools/security_regression.blood -- --offline --group=pack --group=gate || status=1
for lane in starter root_checks negative contract extensions; do
    echo "--- $lane"
    cat "$tmp/$lane.log"
done
exit "$status"
