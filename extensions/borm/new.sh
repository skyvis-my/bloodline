#!/bin/sh
set -eu
root=${BLOODLINE_ROOT:-$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)}
if [ "${1-}" != --render-only ]; then
    exec "$root/bloodline-cli" "$@"
fi
shift
src=$root/extensions/borm
pack=$root/extensions/critical
fail() { echo "bloodline-cli: $*" >&2; exit 2; }
# The native generator validates user options and owns extension installation.
[ "$#" -ge 4 ] && [ "$1" = new ] && [ "$3" = --with ] || fail "expected new DEST --with borm"
dest=$2
profile=$4
shift 4
case "$profile" in
    borm)
        case "${1-}" in
            --with-cache) profile=borm-cache; shift ;;
            --repositories)
                profile=borm-repo
                shift
                if [ "${1-}" = --tenant ]; then profile=borm-tenant; shift; fi ;;
        esac ;;
    *) fail "unknown profile $profile" ;;
esac
[ "$#" -eq 0 ] || fail "unsupported profile argument $1"
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "destination exists: $dest"
mkdir "$dest"
trap 'rm -rf "$dest"' EXIT
trap 'exit 1' INT TERM
mkdir "$dest/hp" "$dest/sql"
cp -R "$src/runtime" "$src/borm.rev" "$src/workspace.blood" "$src/package.lock" "$src/borm.json" "$root/LICENSE" "$dest/"
cp "$src/hp/package.blood" "$dest/hp/"
cp "$src/starter/settings.in" "$dest/hp/settings.blood"
if [ "$profile" = borm-repo ] || [ "$profile" = borm-tenant ]; then
    rm "$dest/borm.rev" "$dest/package.lock"
    sh "$src/context/render.sh" "$root" "$dest" "$profile"
    trap - EXIT
    exit 0
fi
cp "$src/starter/inventory.in" "$dest/hp/inventory.blood"
blood run "$pack/render_critical.blood" -- "$src" "$dest" plain
cp "$src/starter/projects/project_contract.in" "$dest/hp/profile_contract.blood"
cp "$src/starter/projects/project_store.in" "$dest/hp/project_store.blood"
cp "$src/starter/projects.in" "$dest/hp/main.blood"
cp "$src/starter/projects.sql" "$dest/sql/01_projects.sql"
if [ "$profile" = borm-cache ]; then
    cp "$src/starter/projects/project_ready.in" "$dest/hp/project_ready.blood"
    cp "$src/starter/projects/project_cache.in" "$dest/hp/project_cache.blood"
    cp "$src/hp/profile.blood" "$dest/hp/"
    sed -e '/let candidate = settings(mut env)/a\
        let cache_options = cache_settings(mut env)
' -e "/defer pool.close()/r $src/starter/preflight.in" "$src/starter/projects.in" > "$dest/hp/main.blood"
fi
printf '%s\n' "$profile" > "$dest/.bloodline-profile"
cp "$src/starter/README.md" "$dest/README.md"
trap - EXIT
