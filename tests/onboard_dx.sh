#!/bin/sh
# Integration coverage for `bloodline-cli new DIR --template minimal|rest|managed`.
# Every template has to hand the developer a workspace that compiles, and passes its
# own tests when it ships any. Refusals (unknown template, occupied destination)
# must be inert: non-zero exit and no byte written.
set -eu
cd "$(dirname "$0")/.."
export BLOODLINE_ROOT="$PWD"
cli="$PWD/bloodline-cli"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
log="$tmp/log"

ok() { printf 'ok    %s\n' "$1"; }
die() {
    printf 'FAIL  %s\n' "$1" >&2
    sed -n 's/^/      | /p' "$log" >&2
    exit 1
}

# Deterministic tree fingerprint: content hash of every file, path-sorted.
manifest() { (cd "$1" && find . -type f -exec cksum {} + | LC_ALL=C sort); }

# A workspace the template generated: root manifest plus Blood sources.
created() {
    dir=$1; label=$2
    [ -d "$dir" ] || die "$label creates the destination"
    [ -f "$dir/workspace.blood" ] || die "$label writes workspace.blood"
    if [ -z "$(find "$dir" -type f -name '*.blood' -print -quit)" ]; then
        die "$label writes Blood sources"
    fi
}

compiles() {
    dir=$1; label=$2
    (cd "$dir" && blood check) >"$log" 2>&1 || die "$label compiles"
    # `blood test` exits 2 when nothing matches, so only run it for real suites.
    if [ -n "$(find "$dir" -type f -name '*tests.blood' -print -quit)" ]; then
        (cd "$dir" && blood test) >"$log" 2>&1 || die "$label tests pass"
    fi
}

for template in minimal rest managed; do
    dir="$tmp/$template"
    if ! "$cli" new "$dir" --template "$template" >"$log" 2>&1; then
        die "new --template $template"
    fi
    created "$dir" "new --template $template"
    compiles "$dir" "new --template $template"
    ok "new --template $template"
done

if ! "$cli" new "$tmp/equals" --template=rest >"$log" 2>&1; then
    die "new --template=rest (attached value)"
fi
created "$tmp/equals" "new --template=rest"
ok "new --template=rest (attached value)"

if ! "$cli" new "$tmp/plain" >"$log" 2>&1; then
    die "new without --template keeps its default"
fi
created "$tmp/plain" "new without --template"
ok "new without --template keeps its default"

refuses() {
    label=$1; dir=$2; shift 2
    if "$cli" new "$dir" "$@" >"$log" 2>&1; then
        die "$label"
    fi
    grep -qi 'template' "$log" || die "$label reports the template"
    [ ! -e "$dir" ] || die "$label leaves no destination behind"
    ok "$label"
}
refuses "new rejects --template bogus" "$tmp/bogus" --template bogus
refuses "new rejects --template=min" "$tmp/abbrev" --template=min
refuses "new rejects a bare --template" "$tmp/valueless" --template

# Nothing may be written over a destination that already exists, hand-made or generated.
protects() {
    label=$1; dir=$2; shift 2
    mkdir -p "$dir/notes"
    printf 'keep me\n' >"$dir/notes/plan.md"
    printf 'not a workspace\n' >"$dir/workspace.blood"
    before=$(manifest "$dir")
    if "$cli" new "$dir" "$@" >"$log" 2>&1; then
        die "$label"
    fi
    [ "$before" = "$(manifest "$dir")" ] || die "$label keeps existing files"
    ok "$label"
}
protects "new refuses an existing directory" "$tmp/occupied" --template minimal

generated="$tmp/generated"
if ! "$cli" new "$generated" --template minimal >"$log" 2>&1; then
    die "new for the overwrite case"
fi
before=$(manifest "$generated")
if "$cli" new "$generated" --template rest >"$log" 2>&1; then
    die "new refuses to overwrite a generated workspace"
fi
[ "$before" = "$(manifest "$generated")" ] || die "new refuses to overwrite a generated workspace"
ok "new refuses to overwrite a generated workspace"

if ! "$cli" new "$tmp/retry" --template managed >"$log" 2>&1; then
    die "new onto a fresh path after a refusal"
fi
created "$tmp/retry" "new onto a fresh path after a refusal"
ok "new onto a fresh path after a refusal"

file="$tmp/afile"
printf 'plain file\n' >"$file"
before=$(cksum "$file")
if "$cli" new "$file" --template managed >"$log" 2>&1; then
    die "new refuses a destination that is a file"
fi
[ "$before" = "$(cksum "$file")" ] || die "new refuses a destination that is a file"
ok "new refuses a destination that is a file"

printf 'onboard_dx: all checks passed\n'
