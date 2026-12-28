#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p bin
blood pkg fetch
for target in dx logged sampled traced buffered queued quick; do
    blood build "sample.$target.main" --release -o "bin/$target"
done
# Compile the same app with just the empty-header fast path removed.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R bloodline sample plain workspace.blood package.lock "$tmp/"
python3 - "$tmp/bloodline/main.blood" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
a = s.index('    if response.headers.is_empty() {')
b = s.index('    } else {', a)
c = s.index('    move response', b)
assert s[b:c].count('header(mut response') == 2
p.write_text(s[:a] + '''    header(mut response, "X-Content-Type-Options", "nosniff")
    if private_reply { header(mut response, "Cache-Control", "no-store") }
''' + s[c:])
PY
dest="$PWD/bin/setters"
(cd "$tmp" && blood build sample.dx.main --release -o "$dest")
