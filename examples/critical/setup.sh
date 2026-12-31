#!/bin/sh
set -eu
example=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
root=$(CDPATH='' cd -- "$example/../.." && pwd -P)
borm=$root/extensions/borm
case "$#:${2-state}" in
    1:state|2:state|2:archive|2:crud) ;;
    *) echo "usage: sh examples/critical/setup.sh NEW_DIRECTORY [state|archive|crud]" >&2; exit 2 ;;
esac
case "$1" in /*) dest=$1 ;; *) dest=$PWD/$1 ;; esac
profile=${2-state}
"$root/bloodline-cli" new "$dest" --pack critical-service >/dev/null
trap 'rm -rf "$dest"' EXIT
trap 'exit 1' INT TERM
rm -r "$dest/api"
mkdir "$dest/hp"
sed 's/members: \[/members: ["critical", /' "$borm/workspace.blood" > "$dest/workspace.blood"
cp "$example/README.md" "$borm/borm.json" "$dest/"
sed 's/deps: \[/deps: [ Dep { name: "critical", caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio] }/' "$borm/hp/package.blood" > "$dest/hp/package.blood"
cp "$example/enforcement.blood" "$dest/hp/"
cp "$borm/starter/inventory.in" "$dest/hp/inventory.blood"
cp -R "$example/sql" "$dest/"
mkdir -p "$dest/maintenance"
cp "$example/maintenance/state_once.sql" "$dest/maintenance/"
if [ "$profile" != state ]; then rm -r "$dest/critical"; fi
blood run "$root/extensions/critical/render_critical.blood" -- "$borm" "$dest" "$profile" "$example"
trap - EXIT
printf "Prepared Critical %s example in %s\n" "$profile" "$dest"
