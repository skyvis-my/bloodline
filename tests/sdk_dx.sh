#!/bin/sh
# Black box SDK DX test: bloodline-cli client generate and client check against a fresh starter.
# POSIX sh plus the CLI and core utilities only; no compiler, package fetch or other interpreter.
set -eu
cd "$(dirname "$0")/.."
cli="$PWD/bloodline-cli"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

passed=0

pass() {
    passed=$((passed + 1))
    printf 'ok    %s\n' "$1"
}

fail() {
    printf 'FAIL  %s\n' "$1" >&2
    if [ -s "$tmp/log" ]; then
        sed 's/^/      /' "$tmp/log" >&2
    fi
    exit 1
}

# run_cli sets status to the exit code and leaves combined output in tmp/log.
status=0
run_cli() {
    status=0
    "$cli" "$@" >"$tmp/log" 2>&1 || status=$?
}

"$cli" new "$tmp/starter" >/dev/null 2>&1 || fail "starter scaffolding: bloodline-cli new"
cd "$tmp/starter"
mkdir -p sdk

run_cli client generate --lang typescript --out sdk/invoices.ts
[ "$status" -eq 0 ] || fail "client generate --lang typescript exited $status"
[ -s sdk/invoices.ts ] || fail "client generate --lang typescript wrote no sdk/invoices.ts"
pass "client generate --lang typescript writes an sdk"

run_cli client generate --lang blood --out sdk/invoices.blood
[ "$status" -eq 0 ] || fail "client generate --lang blood exited $status"
[ -s sdk/invoices.blood ] || fail "client generate --lang blood wrote no sdk/invoices.blood"
pass "client generate --lang blood writes an sdk"

run_cli client check --lang typescript --out sdk/invoices.ts
[ "$status" -eq 0 ] || fail "client check --lang typescript exited $status on fresh output"
pass "client check --lang typescript passes on fresh output"

printf '\n// hand edit\n' >> sdk/invoices.ts
run_cli client check --lang typescript --out sdk/invoices.ts
[ "$status" -ne 0 ] || fail "client check --lang typescript accepted a drifted file"
[ -s "$tmp/log" ] || fail "client check --lang typescript failed without a reason"
pass "client check --lang typescript reports drift"

run_cli client generate --lang typescript --out sdk/invoices.ts
[ "$status" -eq 0 ] || fail "regenerating a drifted sdk exited $status"
run_cli client check --lang typescript --out sdk/invoices.ts
[ "$status" -eq 0 ] || fail "client check --lang typescript exited $status after regenerate"
pass "generate re-seals a drifted sdk"

run_cli client generate --lang swift --out sdk/invoices.swift
[ "$status" -ne 0 ] || fail "client generate accepted an unknown language"
[ ! -e sdk/invoices.swift ] || fail "client generate wrote sdk/invoices.swift for an unknown language"
pass "client generate refuses an unknown language"

run_cli client refresh --lang typescript
[ "$status" -eq 0 ] && cmp -s sdk/invoices.ts .blood/bloodline/client.ts || fail "initial refresh differs from manual generation"
cp .blood/bloodline/openapi.json .blood/bloodline/playground.json
run_cli make feature invoices
[ "$status" -eq 0 ] || fail "make feature invoices"
run_cli client refresh --lang typescript
[ "$status" -eq 0 ] || fail "compatible route addition rejected"
cmp -s sdk/invoices.ts .blood/bloodline/client.ts && fail "new route absent from SDK"
cmp -s .blood/bloodline/openapi.json .blood/bloodline/playground.json || fail "playground schema stale"
pass "refresh propagates a new feature to SDK and playground"

printf 'sdk_dx: %s pass, 0 fail\n' "$passed"
