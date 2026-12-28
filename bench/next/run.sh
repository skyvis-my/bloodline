#!/bin/sh
# Prepare peer dependencies as described in the respective benchmark guides first.
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "$1"
out=$(cd "$1" && pwd)
shift
for suite in "$@"; do
    echo "--- $suite"
    case "$suite" in
    build)
        sh bench/dx/check.sh
        sh bench/dx/chains/build.sh
        sh bench/dx/uploads/build.sh
        blood build sample.concurrent.main --release -o bin/concurrent
        ;;
    feedback)
        blood run bench/dx/features/edits.blood -- "$out/feedback" --feedback
        ;;
    edit)
        blood run bench/dx/features/edits.blood -- "$out/edit"
        blood run bench/dx/features/edits.blood -- --report "$out/edit" >"$out/edit.md"
        ;;
    concurrent)
        sh bench/dx/bench.sh pool "$out/concurrent" bin/concurrent --clients 16 --mib 100 --trials 3 --aborts 0 >"$out/concurrent.md"
        ;;
    guarded)
        sh bench/dx/bench.sh core "$out/guarded"
        sh bench/dx/bench.sh core "$out/micro" --micro
        sh bench/dx/bench.sh core "$out/quick" --quick
        sh bench/dx/bench.sh report core "$out/guarded" "$out/micro" "$out/quick" >"$out/guarded.md"
        ;;
    chains)
        sh bench/dx/bench.sh chains "$out/chains"
        sh bench/dx/bench.sh chains "$out/edits" --edits
        sh bench/dx/bench.sh report chains "$out/chains" "$out/edits" >"$out/chains.md"
        ;;
    upload)
        sh bench/dx/bench.sh nesting "$out/nesting" bin/nested bin/blust-nested
        sh bench/dx/bench.sh uploads "$out/uploads"
        sh bench/dx/bench.sh report uploads "$out/uploads" "$out/nesting" >"$out/uploads.md"
        ;;
    comparison)
        peer=${BLUST_DIR:-bin/compare}
        blood build --release sample.comparison.main -o "$peer/bench/.deps/bin/bloodline"
        BLUST_DIR="$peer" sh bench/run.sh "$out/comparison" --comparison
        sh bench/report.sh comparison-detail "$out/comparison" >"$out/comparison/RESULTS.md"
        ;;
    scale|payload)
        sh bench/run.sh "$out/$suite" "--$suite"
        sh bench/report.sh experiments "$out/$suite" >"$out/$suite.md"
        ;;
    core)
        sh bench/build.sh
        sh bench/run.sh "$out/core"
        sh bench/report.sh core "$out/core" >"$out/core.md"
        ;;
    *) echo "Unknown suite $suite" >&2; exit 2 ;;
    esac
done
