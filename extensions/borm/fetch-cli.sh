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
(cd "$target" && make toolchain && blood pkg fetch && git diff --exit-code -- package.lock && make cli-build)
