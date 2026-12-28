#!/bin/sh
set -eu
root=$BLOODLINE_ROOT
src=$root/high_pressure
borm=${BORM_ROOT:-$HOME/Projects/bloodflow}
fail() { echo "bloodline-cli: $*" >&2; exit 2; }
dry=no
profile=
critical=no
state_only=no
dest=
db=postgres
while [ "$#" -gt 0 ]; do
    case "$1" in
        new) [ -z "$dest" ] || fail "unexpected new" ;;
        --dry-run) dry=yes ;;
        --critical) critical=yes ;;
        --state-only) state_only=yes ;;
        --profile) shift; [ "${1-}" = high-pressure ] || fail "expected --profile high-pressure"; profile=high-pressure ;;
        --with) shift; [ "${1-}" = borm ] || fail "expected --with borm"; profile=${profile:-borm} ;;
        --db) shift; db=${1-} ;;
        -*) fail "unsupported profile argument $1" ;;
        *) [ -z "$dest" ] || fail "expected exactly one destination"; dest=$1 ;;
    esac
    shift
done
[ -n "$dest" ] && [ -n "$profile" ] || fail "use new DEST --profile high-pressure [--critical [--state-only]] or new DEST --with borm"
[ "$db" = postgres ] || fail "only --db postgres is supported"
if [ "$critical" = yes ]; then
    [ "$profile" = high-pressure ] || fail "--critical requires --profile high-pressure"
    profile=critical
fi
[ "$state_only" = no ] || [ "$critical" = yes ] || fail "--state-only requires --critical"
git -C "$borm" cat-file -e "$(cat "$src/borm.rev"):transactions/state.blood" 2>/dev/null || fail "set BORM_ROOT to a Borm checkout with TxState.Live"
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "destination exists: $dest"
plan="$profile -> $dest (Bloodline, Borm builders, transactions and runtime, borm.json, sql/, routes, openapi, policy check)"
[ "$state_only" = no ] || plan="$plan, state-only commands"
printf '%s\n' "$plan"
[ "$dry" = no ] || exit 0
mkdir "$dest"
trap 'rm -rf "$dest"' EXIT
trap 'exit 1' INT TERM
mkdir "$dest/hp" "$dest/sql"
sh "$src/snapshot.sh" "$dest" transactions select mutations relations expressions adapters/sql
cp -R "$src/runtime" "$root/bloodline" "$src/borm.rev" "$src/workspace.blood" "$src/package.lock" "$src/borm.json" "$root/LICENSE" "$dest/"
cp "$src/hp/package.blood" "$src/hp/pool.blood" "$dest/hp/"
for entry in contract inventory; do
    cp "$src/starter/$entry.in" "$dest/hp/$entry.blood"
done
if [ "$critical" = yes ]; then
    cp "$src/starter/critical_contract.in" "$dest/hp/profile_contract.blood"
    mkdir "$dest/critical"
    cp "$root/addons/weighted-quota/addon_weighted_quota.blood" "$dest/bloodline/"
    sed 's/namespace hp/namespace critical/' "$src/hp/key.blood" > "$dest/critical/key.blood"
    sed '/entry:/d;s/name: "hp"/name: "critical"/' "$src/hp/package.blood" > "$dest/critical/package.blood"
    sed 's/members: \[/members: ["critical", /' "$src/workspace.blood" > "$dest/workspace.blood"
    sed 's/deps: \[/deps: [ Dep { name: "critical", caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio] }/' "$src/hp/package.blood" > "$dest/hp/package.blood"
    for file in "$src"/critical/*.in; do
        cp "$file" "$dest/critical/$(basename "$file" .in).blood"
    done
    if [ "$state_only" = yes ]; then
        sed 's/\[critical\.ProjectCommand\.Archive, \.SetState\]/[critical.ProjectCommand.SetState]/; s|"/projects/1/archive"|"/projects/1/state"|' "$src/starter/critical.in" > "$dest/hp/main.blood"
    else
        cp "$src/starter/critical.in" "$dest/hp/main.blood"
    fi
    cp "$src/critical/"*.sql "$dest/sql/"
else
    cp "$src/starter/project_contract.in" "$dest/hp/profile_contract.blood"
    cp "$src/starter/project_store.in" "$dest/hp/project_store.blood"
    cp "$src/starter/projects.in" "$dest/hp/main.blood"
    cp "$src/starter/projects.sql" "$dest/sql/01_projects.sql"
    if [ "$profile" = high-pressure ]; then
        cp "$src/starter/project_ready.in" "$dest/hp/project_ready.blood"
        cp "$src/starter/project_cache.in" "$dest/hp/project_cache.blood"
        cp "$src/hp/profile.blood" "$dest/hp/"
        sed "/defer pool.close()/r $src/starter/preflight.in" "$src/starter/projects.in" > "$dest/hp/main.blood"
    fi
fi
printf '%s\n' "$profile" > "$dest/.bloodline-profile"
cp "$src/starter/README.md" "$dest/README.md"
trap - EXIT
