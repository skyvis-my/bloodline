#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$root/bin"
(cd "$root/bench/dx/harness" && blood build dxbench.main --release -o "$root/bin/dx-bench") >&2
exec "$root/bin/dx-bench" "$root" "$@"
