#!/bin/sh
# Exercise generator and command dispatch separately from the workspace gate.
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
export BLOODLINE_ROOT="$PWD"
for suite in policy contract_cases cli add slice inspect_slices openapi_diff size model explain dev smoke; do
    blood run "tests/${suite}_test.blood"
done
sh tests/feature_layout.sh
sh tests/slice_cli.sh
blood build sample.traced.main -o bin/traced
blood run tests/otlp_test.blood
