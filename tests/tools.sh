#!/bin/sh
# Exercise generator and command dispatch separately from the workspace gate.
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
for suite in policy contract_cases cli dev add slice inspect_slices openapi_diff explain size smoke model; do
    python3 -B "tests/${suite}_test.py"
done
sh tests/slice_cli.sh
blood build sample.traced.main -o bin/traced
python3 -B tests/otlp_test.py
