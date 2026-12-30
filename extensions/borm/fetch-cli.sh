#!/bin/sh
# The migration CLI needs the full workspace, including the SQLite preparation step.
set -eu
src=$(dirname "$0")
target=${1:?expected a fresh destination}
mkdir "$target"
git init -q "$target"
git -C "$target" fetch -q --depth=1 https://github.com/skyvis-my/borm.git refs/tags/v0.3.0
git -C "$target" checkout -q --detach FETCH_HEAD
test "$(git -C "$target" rev-parse HEAD)" = "$(cat "$src/borm.rev")" || {
    echo "Borm v0.3.0 does not match borm.rev" >&2
    exit 1
}
# Borm prepares SQLite outside its workspace. Keep that child on Borm's
# pinned compiler while the starter itself uses Bloodline's toolchain.
(
    cd "$target"
    BLOOD_TOOLCHAIN=$(sed -n 's/^[[:space:]]*toolchain: "\([^"]*\)".*/\1/p' workspace.blood)
    test -n "$BLOOD_TOOLCHAIN"
    export BLOOD_TOOLCHAIN
    make toolchain
    blood pkg fetch
    git diff --exit-code -- package.lock
    make cli-build
)
