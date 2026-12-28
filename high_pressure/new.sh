#!/bin/sh
set -eu
root=$BLOODLINE_ROOT
src=$root/high_pressure
borm=${BORM_ROOT:-$HOME/Projects/bloodflow}
fail() { echo "bloodline-cli: $*" >&2; exit 2; }
dry=no
profile=
dest=
db=postgres
while [ "$#" -gt 0 ]; do
    case "$1" in
        new) [ -z "$dest" ] || fail "unexpected new" ;;
        --dry-run) dry=yes ;;
        --profile) shift; [ "${1-}" = high-pressure ] || fail "expected --profile high-pressure"; profile=high-pressure ;;
        --with) shift; [ "${1-}" = borm ] || fail "expected --with borm"; profile=${profile:-borm} ;;
        --db) shift; db=${1-} ;;
        -*) fail "unsupported profile argument $1" ;;
        *) [ -z "$dest" ] || fail "expected exactly one destination"; dest=$1 ;;
    esac
    shift
done
[ -n "$dest" ] && [ -n "$profile" ] || fail "use new DEST --profile high-pressure or new DEST --with borm"
[ "$db" = postgres ] || fail "only --db postgres is supported"
git -C "$borm" cat-file -e "$(cat "$src/borm.rev"):transactions/state.blood" 2>/dev/null || fail "set BORM_ROOT to a Borm checkout with TxState.Live"
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "destination exists: $dest"
printf '%s\n' "$profile -> $dest (Bloodline, Borm builders, transactions and runtime, borm.json, sql/, routes, openapi, policy check)"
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
printf '%s\n' "$profile" > "$dest/.bloodline-profile"
cp "$src/starter/README.md" "$dest/README.md"
trap - EXIT
