#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
report() {
    name=$1
    mode=$2
    sh bench/report.sh "$mode" "bench/next/$name" >"$tmp/report.md"
    diff -u "bench/next/$name.md" "$tmp/report.md"
    echo "$name verified"
}
report core core
report scale experiments
report payload experiments
report initial/core core
sh bench/report.sh comparison bench/comparison >"$tmp/comparison.md"
sed -n '5,14p' bench/comparison/README.md >"$tmp/expected.md"
diff -u "$tmp/expected.md" "$tmp/comparison.md"
sh bench/report.sh integration bench/next
sh bench/dx/bench.sh report core bench/next/guarded bench/next/micro bench/next/quick >"$tmp/guarded.md"
sh bench/dx/bench.sh report chains bench/next/chains bench/next/edits >"$tmp/chains.md"
sh bench/dx/bench.sh report uploads bench/next/uploads bench/next/nesting >"$tmp/uploads.md"
blood run bench/dx/features/edits.blood -- --report bench/next/edit >"$tmp/edit.md"
for name in guarded chains uploads edit; do
    diff -u "bench/next/$name.md" "$tmp/$name.md"
    echo "$name verified"
done
