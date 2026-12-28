#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
blood pkg fetch
blood test
blood check
blood lint
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
blood build sample.main --release -o "$tmp/server"
blood build sample.inventory.main -o "$tmp/routes"
"$tmp/routes" > "$tmp/actual"
diff -u tests/routes.txt "$tmp/actual"
mkdir "$tmp/negative"
cp -R bloodline sample plain workspace.blood package.lock "$tmp/negative/"
cp tests/no_guard.blood.invalid "$tmp/negative/sample/negative.blood"
if (cd "$tmp/negative" && blood check) >"$tmp/log" 2>&1; then
    echo 'Expected the unguarded member handler to fail type checking' >&2
    exit 1
fi
for pattern in negative.blood Member Public; do
    grep -q "$pattern" "$tmp/log" || { cat "$tmp/log"; exit 1; }
done
echo 'Unguarded member handler rejected'

# The development skill must generate a working standalone consumer.
python3 skills/bloodline/scripts/new.py "$tmp/starter"
(
    cd "$tmp/starter"
    blood pkg fetch
    blood test
    blood check
    blood lint
    blood build api.main --release -o "$tmp/starter-server"
)
