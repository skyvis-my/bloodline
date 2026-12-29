#!/bin/sh
# Run serially with port 18487 free. Keep the measurements for inspection.
set -eu
cd "$(dirname "$0")/.."
out=${1:?usage: sh tests/hot_reload.sh NEW_OUTPUT_DIRECTORY}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/api"
printf '%s\n' 'Workspace { toolchain: "0.0.25", members: ["api"] }' >"$tmp/workspace.blood"
printf '%s\n' 'Package { name: "api", version: "0.1.0", entry: "api.main" }' >"$tmp/api/package.blood"
{ echo 'namespace api'; cat tools/reload.blood; } >"$tmp/api/main.blood"
(cd "$tmp" && blood test api)

set -- "$out" --hot
if [ -n "${BLOODLINE_HOT_BUDGET_MS:-}" ]; then set -- "$@" --budget-ms "$BLOODLINE_HOT_BUDGET_MS"; fi
blood run bench/dx/features/edits.blood -- "$@"
# The live assertions can also pass via a slow rebuild. Require five numeric edits and the route change to
# exercise the reuse path without imposing a machine-specific SLA.
test "$(grep -c 'Reusing compiled worker' "$out/watcher.log")" -eq 6
