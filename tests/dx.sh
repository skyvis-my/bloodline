#!/bin/sh
# Check the public commands in an independent starter, including actual contract failures.
set -eu
cd "$(dirname "$0")/.."
cli="$PWD/bloodline-cli"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$cli" new "$tmp/app"
cd "$tmp/app"
blood pkg fetch
"$cli" check --strict --json > "$tmp/findings.json"
"$cli" model --namespace api.notes --name CreateNote --field text:text:1:80 \
    --path id --header X-Trace:trace --query 'tag?' > "$tmp/model"
mv "$tmp/model" api/notes.blood
blood check api
if "$cli" model --namespace api.notes --name Invalid --field id:text:1:80 --path id > /dev/null 2>&1; then
    echo 'Accepted two sources for id' >&2
    exit 1
fi
"$cli" test --contracts --execute --boundaries
# Confirm the fixture really consumes these vectors even after a warm verdict.
"$cli" test --contracts > "$tmp/cases.json"
sed 's/"status": 422/"status": 418/g' "$tmp/cases.json" > "$tmp/wrong.json"
if BLOOD_NO_VERDICT_CACHE=1 BLOODLINE_CONTRACT_CASES="$tmp/wrong.json" \
    blood test api -k 'generated contract fixture' >"$tmp/out" 2>&1; then
    echo 'Accepted a deliberately incorrect 418 expectation' >&2
    exit 1
fi
grep -q 'expected 418' "$tmp/out" || { cat "$tmp/out"; exit 1; }

# A new fixture must execute even if a previous invocation already passed.
for probe in 'owner 7 200' 'owner 8 403' 'anonymous 7 403'; do
    set -- $probe
    "$cli" inspect POST "/projects/$2/preview" --trace --fixture "$1" --body '{"name":"example"}' > "$tmp/trace" 2>&1 ||
        { cat "$tmp/trace"; exit 1; }
    grep -q "HTTP $3" "$tmp/trace" || { cat "$tmp/trace"; exit 1; }
done
