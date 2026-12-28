#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# A stable path reuses Blood's incremental store. Always regenerate files.
# A concurrent checkout verification must never share a scratch directory.
mkdir -p bin
root=$PWD
export BLOODLINE_ROOT="$root"
tmp="$PWD/bin/.verify"
if ! mkdir "$tmp" 2>/dev/null; then tmp=$(mktemp -d); fi
trap 'rm -rf "$tmp"' EXIT
blood pkg fetch
export BLOOD_TEST_COHORT=1

# Each lane owns a separate workspace and compiler store. Keep root commands serial.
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
    blood build sample.managed.main --dev -o "$tmp/managed"
    blood run tests/managed.blood -- "$tmp/managed"
    blood run tests/graceful.blood -- "$tmp/managed"
    blood build sample.business.main --dev -o "$tmp/business"
    (cd tests/integration && blood run integration.business.main -- "$tmp/business")
    blood build sample.buffered.main --dev -o "$tmp/buffered"
    blood run tests/buffered.blood -- "$tmp/buffered"
    blood build sample.files.main --dev -o "$tmp/files"
    blood build sample.stream_files.main --dev -o "$tmp/stream-files"
    blood build sample.store_files.main --dev -o "$tmp/store-files"
    (cd tests/integration && blood run integration.files.main -- "$tmp/files" "$tmp/stream-files")
    (cd tests/integration && blood run integration.store.main -- "$tmp/store-files")
    blood build sample.concurrent.main --dev -o "$tmp/concurrent"
    (cd tests/integration && blood run integration.parallel_uploads.main -- "$tmp/concurrent")
}

negative() {
    mkdir "$tmp/negative"
    cp -R bloodline sample plain workspace.blood package.lock "$tmp/negative/"
    (cd "$tmp/negative" && "$root/bloodline-cli" addons enable sensitive)
    for fixture in access_wrong_level no_guard wrong_context unfinished sensitive_json sensitive_display; do
        cp "tests/$fixture.blood.invalid" "$tmp/negative/sample/negative.blood"
        if (cd "$tmp/negative" && blood check) >"$tmp/log" 2>&1; then
            echo "Expected $fixture to fail compilation" >&2
            exit 1
        fi
        case "$fixture" in
            access_wrong_level) patterns="type_mismatch Node Level" ;;
            unfinished) patterns="linear_not_consumed pending" ;;
            sensitive_json) patterns="type_argument std.json.encode Discard linear" ;;
            sensitive_display) patterns="trait_impl std.Show" ;;
            *) patterns="type_mismatch Member Public" ;;
        esac
        for pattern in negative.blood $patterns; do
            grep -q "$pattern" "$tmp/log" || { cat "$tmp/log"; exit 1; }
        done
        echo "Rejected $fixture as expected"
    done
}

starter() {
    blood run skills/bloodline/scripts/new.blood -- "$tmp/starter"
    cd "$tmp/starter"
    blood pkg fetch
    # root_checks runs the shared library suite. Exercise only the generated API here.
    blood test api
    blood check
    blood lint
    blood build api.contract.main -o "$tmp/starter-contract"
    "$tmp/starter-contract" >"$tmp/starter.json"
    blood run "$root/tools/policy.blood" -- --allowlist "$root/tests/starter-public.txt" --openapi "$tmp/starter.json"
    blood build api.main --release -o "$tmp/starter-server"
}

addons() { blood run tests/addons_test.blood; }

contract() {
    blood run bench/dx/features/contracts.blood -- --report security/peers >"$tmp/report.md"
    diff -u security/peers/report.md "$tmp/report.md"
    # Each fixture changes one independent invariant in an otherwise complete report.
    reject_report() {
        if blood run bench/dx/features/contracts.blood -- --report "$tmp" >/dev/null; then
            echo "Report accepted $1" >&2
            exit 1
        fi
    }
    sed '1s/"status":200/"status":500/' security/peers/contracts.jsonl >"$tmp/contracts.jsonl"
    reject_report "a stale verdict"
    sed '1p;2d' security/peers/contracts.jsonl >"$tmp/contracts.jsonl"
    reject_report "a duplicate replacing a missing observation"
    sed '/"name":"bloodline","case":"wrong media"/s/"required":true/"required":false/' security/peers/contracts.jsonl >"$tmp/contracts.jsonl"
    reject_report "a peer policy exemption on Bloodline"
    sh bench/dx/features/run.sh "$tmp/check" --bloodline-only
}

pids=""
for lane in starter root_checks negative contract addons; do
    (set -e; "$lane") >"$tmp/$lane.log" 2>&1 &
    pids="$pids $!"
done
status=0
for pid in $pids; do
    wait "$pid" || status=1
done
for lane in starter root_checks negative contract addons; do
    echo "--- $lane"
    cat "$tmp/$lane.log"
done
exit "$status"
