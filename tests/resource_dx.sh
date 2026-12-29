#!/bin/sh
# Black box journey test for `bloodline-cli add resource`: scaffold a starter, plan the
# resource, generate it, compile it, then read the route table and OpenAPI document back.
# Only the published CLI surface and the compiler are observed, so generated file layout,
# record formats and message wording may change freely.
set -eu
cd "$(dirname "$0")/.."
cli="$PWD/bloodline-cli"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/app"

# Fixed literal, split on purpose so every flag and value stays its own argument.
spec="--field quantity:uint:1:100 --field product:text:1:120 --guard member"

step() { printf 'PASS  %s\n' "$1"; }
stop() {
    if [ -s "$2" ]; then sed -e 's/^/      | /' "$2" >&2; fi
    printf 'FAIL  %s\n' "$1" >&2
    exit 1
}
want() { grep -Eq "$2" "$1" || stop "$3" "$1"; }
count() { grep -Eic "$1" "$2" || true; }

# Application sources and manifests only: the vendored framework copy and build output
# are not part of this contract.
snapshot() {
    (
        cd "$app"
        find . -type f ! -path './bloodline/*' ! -path './bin/*' -print | LC_ALL=C sort |
            while IFS= read -r file; do
                printf '%s %s\n' "$file" "$(cksum < "$file")"
            done
    ) > "$1"
}

"$cli" new "$app" > "$tmp/new.log" 2>&1 || stop "bloodline-cli new failed" "$tmp/new.log"
cd "$app"
[ -f workspace.blood ] || stop "new produced no workspace manifest" "$tmp/new.log"
blood pkg fetch > "$tmp/fetch.log" 2>&1 || stop "blood pkg fetch failed on the starter" "$tmp/fetch.log"
step "new DIR scaffolds a buildable starter"

"$cli" routes > "$tmp/routes.before" 2>&1 || stop "bloodline-cli routes failed on the starter" "$tmp/routes.before"
guarded_before=$(count 'guard' "$tmp/routes.before")
snapshot "$tmp/pristine"

"$cli" --dry-run add resource orders $spec > "$tmp/dry.log" 2>&1 ||
    stop "--dry-run add resource failed (is the subcommand wired up yet?)" "$tmp/dry.log"
[ -s "$tmp/dry.log" ] || stop "--dry-run add resource printed no plan" "$tmp/dry.log"
snapshot "$tmp/dry"
cmp -s "$tmp/pristine" "$tmp/dry" ||
    stop "--dry-run add resource modified the workspace" "$tmp/dry.log"
step "--dry-run plans without touching files"

"$cli" add resource orders $spec > "$tmp/add.log" 2>&1 ||
    stop "add resource orders failed" "$tmp/add.log"
snapshot "$tmp/added"
if cmp -s "$tmp/pristine" "$tmp/added"; then
    stop "add resource orders changed no files" "$tmp/add.log"
fi
step "add resource orders writes into the starter"

blood pkg fetch > "$tmp/fetch2.log" 2>&1 || stop "blood pkg fetch failed after add resource" "$tmp/fetch2.log"
blood test > "$tmp/test.log" 2>&1 || stop "blood test failed after add resource" "$tmp/test.log"
step "blood test passes on the generated resource"
"$cli" test --contracts --execute --boundaries > "$tmp/cases.log" 2>&1 ||
    stop "generated credentialed cases did not reach resource validation" "$tmp/cases.log"
step "contract fixtures use the owner of the resource stub"

"$cli" routes > "$tmp/routes" 2>&1 || stop "bloodline-cli routes failed after add resource" "$tmp/routes"
want "$tmp/routes" '[oO]rders' "the route table lists no orders route"
if grep -i 'orders' "$tmp/routes" | grep -qi 'public'; then
    stop "--guard member left orders routes public" "$tmp/routes"
fi
if [ "$(count 'guard' "$tmp/routes")" -le "$guarded_before" ]; then
    stop "no guarded route appeared for orders" "$tmp/routes"
fi
step "routes register orders behind a guard"

"$cli" openapi > "$tmp/spec.json" 2>&1 || stop "bloodline-cli openapi failed" "$tmp/spec.json"
want "$tmp/spec.json" '/orders' "the OpenAPI document has no orders path"
want "$tmp/spec.json" '"quantity"' "quantity is missing from the OpenAPI document"
want "$tmp/spec.json" '"product"' "product is missing from the OpenAPI document"
want "$tmp/spec.json" '"minimum"[[:space:]]*:[[:space:]]*1[[:space:]]*[,}]' "no lower bound of 1 in the OpenAPI document"
want "$tmp/spec.json" '"maximum"[[:space:]]*:[[:space:]]*100[[:space:]]*[,}]' "quantity does not cap at 100"
want "$tmp/spec.json" '"maxLength"[[:space:]]*:[[:space:]]*120[[:space:]]*[,}]' "product does not cap at 120"
want "$tmp/spec.json" '"x-bloodline-guarded"[[:space:]]*:[[:space:]]*true' "no guarded operation in the OpenAPI document"
step "openapi publishes both fields with their bounds and a guard"

snapshot "$tmp/before-dup"
if "$cli" add resource orders $spec > "$tmp/dup.log" 2>&1; then
    stop "a duplicate add resource orders was accepted" "$tmp/dup.log"
fi
snapshot "$tmp/after-dup"
cmp -s "$tmp/before-dup" "$tmp/after-dup" ||
    stop "the rejected duplicate add left the workspace changed" "$tmp/dup.log"
step "duplicate resource rejected without partial writes"
