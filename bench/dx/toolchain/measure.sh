#!/bin/sh
# Run both backends with the same release compiler, serially on port 18487.
set -eu
tool=$(CDPATH='' cd -- "${1:?expected toolchain directory}" && pwd -P)
mkdir "${2:?expected new output directory}"
out=$(CDPATH='' cd -- "$2" && pwd -P)
cd "$(dirname "$0")/../../.."
test -x "$tool/blood"
test -d "$tool/std-store"
export PATH="$tool:$PATH" BLOOD_STD_STORE="$tool/std-store" BLOOD_JOBS=8
unset BLOOD_DEV_STATS BLOOD_DEV_FRESH BLOOD_DEV_STRICT
for backend in llvm arm64; do
    export BLOOD_DEV_BACKEND="$backend"
    if [ "$backend" = arm64 ]; then export BLOOD_DEV_STRICT=1; fi
    for lane in handlers cold; do
        blood run bench/dx/features/edits.blood -- "$out/$backend-$lane" "--$lane"
    done
done
sh tests/hot_reload.sh "$out/arm64-numeric"
unset BLOOD_DEV_BACKEND BLOOD_DEV_STRICT
BLOODLINE_LIVE_TIMING=1 blood run bench/dx/features/edits.blood -- "$out/resident" --resident
grep -E '^(Resident worker|Published handler|Loaded handler)' "$out/resident/watcher.log" > "$out/resident/timing.txt"
