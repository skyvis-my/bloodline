#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
sh bench/dx/build.sh
blood build sample.main --release -o bin/sample
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sh bench/dx/bench.sh verify
for mode in core quick micro; do
    set -- core "$tmp/$mode" --check
    if [ "$mode" != core ]; then set -- "$@" "--$mode"; fi
    bin/dx-bench "$PWD" "$@"
done
