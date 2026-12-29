#!/bin/sh
set -eu
root=$BLOODLINE_ROOT
src=$root/high_pressure
borm=${BORM_ROOT:-$HOME/Projects/bloodflow}
fail() { echo "bloodline-cli: $*" >&2; exit 2; }
dry=no
profile=
critical=no
archive=no
state_only=no
crud=no
dest=
db=postgres
while [ "$#" -gt 0 ]; do
    case "$1" in
        new) [ -z "$dest" ] || fail "unexpected new" ;;
        --dry-run) dry=yes ;;
        --critical) critical=yes ;;
        --crud) crud=yes ;;
        --with-archive) archive=yes ;;
        --state-only) state_only=yes ;;
        --profile) shift; [ "${1-}" = high-pressure ] || fail "expected --profile high-pressure"; profile=high-pressure ;;
        --with) shift; [ "${1-}" = borm ] || fail "expected --with borm"; profile=${profile:-borm} ;;
        --db) shift; db=${1-} ;;
        -*) fail "unsupported profile argument $1" ;;
        *) [ -z "$dest" ] || fail "expected exactly one destination"; dest=$1 ;;
    esac
    shift
done
[ -n "$dest" ] && [ -n "$profile" ] || fail "use new DEST --profile high-pressure [--critical [--state-only|--with-archive|--crud]] or new DEST --with borm"
[ "$db" = postgres ] || fail "only --db postgres is supported"
if [ "$critical" = yes ]; then
    [ "$profile" = high-pressure ] || fail "--critical requires --profile high-pressure"
    profile=critical
fi
[ "$state_only" = no ] || [ "$critical" = yes ] || fail "--state-only requires --critical"
if [ "$crud" = yes ]; then
    [ "$critical" = yes ] && [ "$state_only" = no ] || fail "--crud requires --critical without --state-only"
fi
if [ "$archive" = yes ]; then
    [ "$critical" = yes ] && [ "$crud" = no ] && [ "$state_only" = no ] || fail "--with-archive requires --critical without --crud or --state-only"
elif [ "$critical" = yes ] && [ "$crud" = no ]; then
    state_only=yes
fi
git -C "$borm" cat-file -e "$(cat "$src/borm.rev"):transactions/state.blood" 2>/dev/null || fail "set BORM_ROOT to a Borm checkout with TxState.Live"
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "destination exists: $dest"
plan="$profile -> $dest (Bloodline, Borm builders, transactions and runtime, borm.json, sql/, routes, openapi, policy check)"
[ "$state_only" = no ] || plan="$plan, state-only commands"
[ "$archive" = no ] || plan="$plan, archive and state commands"
[ "$crud" = no ] || plan="$plan, guarded project CRUD"
printf '%s\n' "$plan"
[ "$dry" = no ] || exit 0
mkdir "$dest"
trap 'rm -rf "$dest"' EXIT
trap 'exit 1' INT TERM
mkdir "$dest/hp" "$dest/sql"
sh "$src/snapshot.sh" "$dest" transactions select mutations relations expressions adapters/sql
cp -R "$src/runtime" "$root/bloodline" "$src/borm.rev" "$src/workspace.blood" "$src/package.lock" "$src/borm.json" "$root/LICENSE" "$dest/"
cp "$src/hp/package.blood" "$src/hp/pool.blood" "$dest/hp/"
cp "$src/starter/inventory.in" "$dest/hp/inventory.blood"
if [ "$critical" = yes ]; then
    mkdir "$dest/critical"
    cp "$root/addons/weighted-quota/addon_weighted_quota.blood" "$dest/bloodline/"
    sed 's/namespace hp/namespace critical/' "$src/hp/key.blood" > "$dest/critical/key.blood"
    sed '/entry:/d;s/name: "hp"/name: "critical"/' "$src/hp/package.blood" > "$dest/critical/package.blood"
    sed 's/members: \[/members: ["critical", /' "$src/workspace.blood" > "$dest/workspace.blood"
    sed 's/deps: \[/deps: [ Dep { name: "critical", caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio] }/' "$src/hp/package.blood" > "$dest/hp/package.blood"
    preset=state
    [ "$archive" = no ] || preset=archive
    [ "$crud" = no ] || preset=crud
    blood run "$src/render_critical.blood" -- "$src" "$dest" "$preset"
    cp "$src/starter/enforcement.in" "$dest/hp/enforcement.blood"
    cp "$src/critical/"*.sql "$dest/sql/"
else
    blood run "$src/render_critical.blood" -- "$src" "$dest" plain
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
