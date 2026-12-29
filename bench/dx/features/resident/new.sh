#!/bin/sh
# Create an isolated, local-only demo. Never replace an existing application.
set -eu
here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
root=$(CDPATH='' cd -- "$here/../../../.." && pwd -P)
dest=${1:?expected a new workspace directory}
if [ -e "$dest" ] || [ -L "$dest" ]; then echo "destination exists" >&2; exit 2; fi
"$root/bloodline-cli" new "$dest" --template minimal
rm "$dest/api/contract.blood" "$dest/api/inventory.blood" "$dest/api/tests.blood"
cp "$here"/*.blood "$here/loader.c" "$dest/api/"
if [ "${2:-}" = --logic ]; then
    rm "$dest/api/live.blood"
    cp "$here/logic/backend.blood" "$dest/api/"
    mkdir -p "$dest/logic/read"
    printf '%s\n' read > "$dest/logic/live.module"
    cp "$here/logic/workspace.blood" "$dest/logic/"
    cp "$here/logic/read/"*.blood "$dest/logic/read/"
fi
(cd "$dest" && blood pkg fetch)
