#!/bin/sh
set -eu
root=$BLOODLINE_ROOT
src=$root/extensions/borm
pack=$root/extensions/critical
fail() { echo "bloodline-cli: $*" >&2; exit 2; }
dry=no
profile=
cache=no
repositories=no
tenant=no
critical=no
modules=
archive=no
state_only=no
crud=no
dest=
db=postgres
while [ "$#" -gt 0 ]; do
    case "$1" in
        new) [ -z "$dest" ] || fail "unexpected new" ;;
        --dry-run) dry=yes ;;
        --with-borm) repositories=yes; profile=borm ;;
        --tenant) tenant=yes ;;
        --with-cache) cache=yes ;;
        --crud) crud=yes ;;
        --with-archive) archive=yes ;;
        --state-only) state_only=yes ;;
        --with) shift; case "${1-}" in
            critical) critical=yes ;;
            borm) profile=borm ;;
            cache|observability|proxy|sensitive|auth|compression|file-storage|image-validation|instrumentation|jobs|receipts|redis-cache|response-cache|trusted-proxy|webhooks|weighted-quota) modules="$modules $1" ;;
            *) fail "unknown extension ${1-}" ;;
        esac ;;
        --with=borm) profile=borm ;;
        --with=critical) critical=yes ;;
        --db) shift; db=${1-} ;;
        -*) fail "unsupported profile argument $1" ;;
        *) [ -z "$dest" ] || fail "expected exactly one destination"; dest=$1 ;;
    esac
    shift
done
[ -n "$dest" ] || fail "expected a destination"
[ "$db" = postgres ] || fail "only --db postgres is supported"
if [ "$tenant" = yes ] && [ "$repositories" != yes ]; then fail "--tenant requires --with-borm"; fi
if [ "$repositories" = yes ]; then
    [ "$critical$cache$archive$state_only$crud$modules" = nonononono ] || fail "incompatible repository starter options"
    profile=borm-repo
    if [ "$tenant" = yes ]; then profile=borm-tenant; fi
elif [ "$critical" = yes ]; then
    [ "$cache" = no ] || fail "--with-cache is only supported with --with borm"
    profile=critical
else
    [ "$profile" = borm ] || fail "--with-cache requires --with borm"
    [ "$cache" = no ] || profile=borm-cache
fi
[ "$state_only" = no ] || [ "$critical" = yes ] || fail "--state-only requires --with critical"
if [ "$crud" = yes ]; then
    [ "$critical" = yes ] && [ "$state_only" = no ] || fail "--crud requires --with critical without --state-only"
fi
if [ "$archive" = yes ]; then
    [ "$critical" = yes ] && [ "$crud" = no ] && [ "$state_only" = no ] || fail "--with-archive requires --with critical without --crud or --state-only"
elif [ "$critical" = yes ] && [ "$crud" = no ]; then
    state_only=yes
fi
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "destination exists: $dest"
plan="$profile -> $dest (Bloodline, Borm builders, transactions and runtime, borm.json, sql/, routes, openapi, policy check)"
[ "$critical" = no ] || plan="$plan, receipts and weighted-quota"
[ "$state_only" = no ] || plan="$plan, state-only commands"
[ "$archive" = no ] || plan="$plan, archive and state commands"
[ "$crud" = no ] || plan="$plan, guarded project CRUD"
printf '%s\n' "$plan"
[ "$dry" = no ] || exit 0
mkdir "$dest"
trap 'rm -rf "$dest"' EXIT
trap 'exit 1' INT TERM
mkdir "$dest/hp" "$dest/sql"
cp -R "$src/runtime" "$root/bloodline" "$src/borm.rev" "$src/workspace.blood" "$src/package.lock" "$src/borm.json" "$root/LICENSE" "$dest/"
cp "$src/hp/package.blood" "$src/hp/pool.blood" "$dest/hp/"
if [ "$repositories" = yes ]; then
    rm "$dest/package.lock"
    sh "$src/context/render.sh" "$root" "$dest" "$profile"
    trap - EXIT
    exit 0
fi
cp "$src/starter/inventory.in" "$dest/hp/inventory.blood"
if [ "$critical" = yes ]; then
    mkdir "$dest/critical"
    modules="critical $modules"
    shared="$pack/runtime"
    cp "$shared/core.blood" "$shared/key.blood" "$dest/critical/"
    sed '/entry:/d;s/name: "hp"/name: "critical"/' "$src/hp/package.blood" > "$dest/critical/package.blood"
    sed 's/members: \[/members: ["critical", /' "$src/workspace.blood" > "$dest/workspace.blood"
    sed 's/deps: \[/deps: [ Dep { name: "critical", caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio] }/' "$src/hp/package.blood" > "$dest/hp/package.blood"
    preset=state
    [ "$archive" = no ] || preset=archive
    [ "$crud" = no ] || preset=crud
    blood run "$pack/render_critical.blood" -- "$src" "$dest" "$preset"
    cp "$pack/enforcement.in" "$dest/hp/enforcement.blood"
    cp "$pack/migrations/"*.sql "$dest/sql/"
else
    blood run "$pack/render_critical.blood" -- "$src" "$dest" plain
    cp "$src/starter/projects/project_contract.in" "$dest/hp/profile_contract.blood"
    cp "$src/starter/projects/project_store.in" "$dest/hp/project_store.blood"
    cp "$src/starter/projects.in" "$dest/hp/main.blood"
    cp "$src/starter/projects.sql" "$dest/sql/01_projects.sql"
    if [ "$cache" = yes ]; then
        modules="$modules redis-cache"
        cp "$src/starter/projects/project_ready.in" "$dest/hp/project_ready.blood"
        cp "$src/starter/projects/project_cache.in" "$dest/hp/project_cache.blood"
        cp "$src/hp/profile.blood" "$dest/hp/"
        sed "/defer pool.close()/r $src/starter/preflight.in" "$src/starter/projects.in" > "$dest/hp/main.blood"
    fi
fi
if [ -n "$modules" ]; then
    (cd "$dest" && blood run "$root/tools/skills/bloodline/scripts/extensions.blood" -- enable $modules)
fi
printf '%s\n' "$profile" > "$dest/.bloodline-profile"
cp "$src/starter/README.md" "$dest/README.md"
trap - EXIT
