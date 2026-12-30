#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
umask 077
work=$(mktemp -d /tmp/bloodline-recovery-fixtures.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

valid=tests/assurance/recovery.valid.json
validate() {
    blood run tools/assurance/recovery.blood -- "$@"
}
reject() {
    expected=$1
    shift
    if validate "$@" > "$work/stdout" 2> "$work/stderr"; then
        echo "Recovery validator accepted invalid evidence ($expected)" >&2
        exit 1
    fi
    if ! grep -F "$expected" "$work/stderr" >&2; then
        cat "$work/stderr" >&2
        exit 1
    fi
    test ! -s "$work/stdout"
}
mutate() {
    sed "$1" "$valid" > "$work/report.json"
    reject "$2" "$work/report.json"
}

validate "$valid"
validate "$valid" --max-concurrency-ms 312 --max-crash-restart-ms 0 --max-promotion-ms 198 --max-restore-ms 300000
reject 'concurrency_ms exceeds the operator limit' "$valid" --max-concurrency-ms 311
reject 'promotion_ms exceeds the operator limit' "$valid" --max-promotion-ms 197
reject 'restore_ms exceeds the operator limit' "$valid" --max-restore-ms 299999
reject 'repeated option --max-restore-ms' "$valid" --max-restore-ms 300000 --max-restore-ms 300000

mutate 's/local_postgresql_ledger/production/' 'unexpected recovery report scope'
mutate 's/"clients": 8/"clients": 0/' 'clients must equal 8'
mutate 's/136/135/' 'race_acknowledgements must equal 136'
mutate 's/129/128/' 'race_unique must equal 129'
mutate 's/133/134/' 'final_entries must equal 133'
mutate 's/"missing_acknowledged_entries": 0/"missing_acknowledged_entries": 1/' 'missing_acknowledged_entries must equal 0'
mutate '/"missing_acknowledged_entries"/d' 'a required report field is missing'
mutate 's/"old_primary_fenced": true/"old_primary_fenced": false/' 'old_primary_fenced must be true'
mutate 's/"clients": 8,/"clients": 8, "clients": 8,/' 'duplicate report field clients'
mutate 's/"concurrency_ms": 312/"concurrency_ms": 3.5/' 'concurrency_ms must be nonnegative integer milliseconds'
mutate 's/"crash_restart_ms": 0/"crash_restart_ms": -1/' 'crash_restart_ms must be nonnegative integer milliseconds'
mutate 's/300000/300001/' 'restore_ms exceeds the local drill limit'
mutate 's/http_recovery/host_loss/' 'untested is missing http_recovery'
cat "$valid" "$valid" > "$work/report.json"
reject 'report must contain one valid JSON object' "$work/report.json"
