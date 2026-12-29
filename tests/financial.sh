#!/bin/sh
# Fixed local qualification gates. Send logs to stderr and JSON Lines to stdout.
set -eu
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d /tmp/bloodline-financial.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM HUP
gate() {
    name=$1
    shift
    if "$@" >&2; then
        printf '{"gate":"%s","passed":true}\n' "$name"
    else
        printf '{"gate":"%s","passed":false}\n' "$name"
        exit 1
    fi
}
verify_recovery() {
    sh examples/banking/qualification/verify.sh > "$work/recovery.json" &&
        blood run tools/assurance/recovery.blood -- "$work/recovery.json" "$@"
}
cp extensions/ledger/*.blood "$work/"
gate money sh -ec 'cd "$1"; blood check --offline && blood test && blood run negative.blood' sh "$work"
gate journal sh extensions/ledger/tests/verify.sh
gate controls sh extensions/controls/verify.sh
gate banking sh examples/banking/run.sh verify
gate commerce env MARKET_LEDGER=true sh examples/commerce/run.sh verify
gate recovery verify_recovery "$@"
cat "$work/recovery.json"
printf '%s\n' '{"scope":"local_financial_qualification","complete":true}'
