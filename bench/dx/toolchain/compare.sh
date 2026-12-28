#!/bin/sh
# Use the same checkout, HTTP probe, job counts and test sequence for both
# compilers. Alternate which one runs first between workloads.
set -eu
before=$(CDPATH='' cd -- "${1:?previous toolchain directory}" && pwd -P)
after=$(CDPATH='' cd -- "${2:?candidate toolchain directory}" && pwd -P)
mkdir "${3:?new result directory}"
out=$(CDPATH='' cd -- "$3" && pwd -P)
cd "$(dirname "$0")/../../.."
unset BLOOD_DEV_STATS BLOOD_DEV_FRESH BLOOD_DEV_STRICT BLOOD_DEV_BACKEND BLOOD_LIBLLVM BLOOD_LIBLLVM_TRACE
export BLOOD_DEV_CC=clang BLOODLINE_LIVE_TIMING=1
run_lane() (
    tool=$1
    tag=$2
    lane=$3
    test -x "$tool/blood"
    test -d "$tool/std-store"
    export PATH="$tool:$PATH" BLOOD_STD_STORE="$tool/std-store"
    if [ "$lane" = resident ]; then
        export BLOOD_JOBS=4
    else
        export BLOOD_JOBS=8 BLOOD_DEV_BACKEND=arm64 BLOOD_DEV_STRICT=1
    fi
    echo "$tag $lane"
    uptime
    blood run bench/dx/features/edits.blood -- "$out/$tag-$lane" "--$lane"
    if [ "$lane" = resident ]; then
        grep -E '^(Resident worker|Published handler|Loaded handler)' "$out/$tag-$lane/watcher.log" > "$out/$tag-$lane/timing.txt"
    fi
)
run_lane "$before" before resident
run_lane "$after" after resident
run_lane "$after" after cold
run_lane "$before" before cold
