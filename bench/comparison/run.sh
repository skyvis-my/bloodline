#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
if [ -z "${1:-}" ] || [ "${1#-}" != "$1" ] || [ "$#" -gt 2 ] ||
    { [ "$#" -eq 2 ] && [ "$2" != --check ]; }; then
    echo "Usage: sh bench/comparison/run.sh NEW_OUTPUT_DIRECTORY [--check]" >&2
    exit 2
fi
out=$1
shift
if [ -e "$out" ]; then
    echo "Output already exists: $out" >&2
    exit 1
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export BLOODLINE_COMPARISON_BIN="$tmp/bloodline"
blood build --release sample.comparison.main -o "$BLOODLINE_COMPARISON_BIN"
sh bench/run.sh "$out" --comparison "$@"
if [ "$#" -eq 0 ]; then
    sh bench/report.sh comparison-detail "$out" > "$tmp/RESULTS.md"
    sh bench/report.sh comparison "$out" > "$tmp/summary.md"
    mv "$tmp/RESULTS.md" "$tmp/summary.md" "$out/"
    cat "$out/summary.md"
fi
