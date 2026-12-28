#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# A stable path reuses Blood's incremental store. Always regenerate files.
# A concurrent checkout verification must never share a scratch directory.
mkdir -p bin
root=$PWD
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
    python3 -B tools/policy.py --allowlist tests/public-allowlist.txt --openapi "$tmp/sample.json"
    blood build sample.managed.main --dev -o "$tmp/managed"
    python3 -B tests/managed.py "$tmp/managed"
    blood build sample.business.main --dev -o "$tmp/business"
    python3 -B tests/business.py "$tmp/business"
    blood build sample.buffered.main --dev -o "$tmp/buffered"
    python3 tests/buffered.py "$tmp/buffered"
    blood build sample.files.main --dev -o "$tmp/files"
    blood build sample.stream_files.main --dev -o "$tmp/stream-files"
    blood build sample.store_files.main --dev -o "$tmp/store-files"
    python3 -B tests/files.py "$tmp/files" "$tmp/stream-files"
    python3 -B tests/store.py "$tmp/store-files"
    blood build sample.concurrent.main --dev -o "$tmp/concurrent"
    python3 -B tests/parallel_uploads.py "$tmp/concurrent"
}

negative() {
    mkdir "$tmp/negative"
    cp -R bloodline sample plain workspace.blood package.lock "$tmp/negative/"
    (cd "$tmp/negative" && "$root/bloodline-cli" addons enable sensitive)
    for fixture in no_guard wrong_context unfinished sensitive_json sensitive_display; do
        cp "tests/$fixture.blood.invalid" "$tmp/negative/sample/negative.blood"
        if (cd "$tmp/negative" && blood check) >"$tmp/log" 2>&1; then
            echo "Expected $fixture to fail compilation" >&2
            exit 1
        fi
        case "$fixture" in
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
    python3 skills/bloodline/scripts/new.py "$tmp/starter"
    cd "$tmp/starter"
    blood pkg fetch
    # root_checks runs the shared library suite. Exercise only the generated API here.
    blood test api
    blood check
    blood lint
    blood build api.contract.main -o "$tmp/starter-contract"
    "$tmp/starter-contract" >"$tmp/starter.json"
    python3 -B "$root/tools/policy.py" --allowlist "$root/tests/starter-public.txt" --openapi "$tmp/starter.json"
    blood build api.main --release -o "$tmp/starter-server"
}

addons() { python3 -B tests/addons_test.py; }

contract() {
    python3 -B tests/peer_report_test.py
    python3 -O bench/dx/features/run.py "$tmp/check" --bloodline-only --contracts --scratch "$tmp"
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
