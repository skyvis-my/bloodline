#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
export BLOODLINE_ROOT="$PWD"
blood run tools/security_regression.blood -- --self-test
catalog=$(mktemp)
trap 'rm -f "$catalog"' 0
blood run tools/skills/bloodline/scripts/extensions.blood -- catalog > "$catalog"
if ! diff -u extensions/CATALOG.md "$catalog"; then
    echo "Extension catalog has changed. See extensions/README.md to regenerate it." >&2
    exit 1
fi
for suite in policy contract_cases cli add slice inspect_slices openapi_diff size model explain dev smoke; do
    case "$suite" in cli|add|slice|inspect_slices|dev) dir=cli ;; *) dir=contracts ;; esac
    blood run "tests/$dir/${suite}_test.blood"
done
blood run tests/assurance/modules.blood
blood run tests/assurance/map_scope.blood
blood run tools/skill_effectiveness.blood -- --self-test
sh tests/assurance/recovery.sh
sh tests/dx/feature_layout.sh
sh tests/runtime/slice_cli.sh
blood build sample.traced.main -o bin/traced
blood run tests/contracts/otlp_test.blood
