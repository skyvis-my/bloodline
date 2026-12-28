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
        python3 bench/dx/features/feedback.py "$out/feedback"
        ;;
    concurrent)
        python3 bench/dx/uploads/pool_load.py bin/concurrent "$out/concurrent" --clients 16 --mib 100 --trials 3 --aborts 0 >"$out/concurrent.md"
        ;;
    edit)
        (cd bench/dx/features
        ../.venv/bin/python run.py "$out/edit"
        ../.venv/bin/python report.py "$out/edit" >"$out/edit.md")
        ;;
    guarded)
        (cd bench/dx
        .venv/bin/python run.py "$out/guarded"
        .venv/bin/python run.py "$out/micro" --micro
        .venv/bin/python run.py "$out/quick" --quick
        .venv/bin/python report.py "$out/guarded" "$out/micro" "$out/quick" >"$out/guarded.md")
        ;;
    chains)
        (cd bench/dx/chains
        python3 run.py "$out/chains"
        python3 run.py "$out/edits" --edits
        python3 report.py "$out/chains" "$out/edits" >"$out/chains.md")
        ;;
    upload)
        (cd bench/dx/uploads
        python3 nesting.py ../../../bin/nested ../../../bin/blust-nested "$out/nesting"
        .venv/bin/python run.py "$out/uploads"
        .venv/bin/python report.py "$out/uploads" "$out/nesting" >"$out/uploads.md")
        ;;
    comparison)
        peer=${BLUST_DIR:-bin/compare}
        blood build --release sample.comparison.main -o "$peer/bench/.deps/bin/bloodline"
        python3 -I bench/comparison/prepare.py "$peer"
        python3 -I "$peer/bench/compare.py" 1 1024 64
        python3 -I "$peer/bench/compare.py"
        mkdir "$out/comparison"
        cp "$peer/bench/results/runs.tsv" "$peer/bench/results/RESULTS.md" "$out/comparison/"
        ;;
    scale|payload)
        python3 bench/run.py "$out/$suite" "--$suite"
        python3 bench/experiments.py "$out/$suite" >"$out/$suite.md"
        ;;
    core)
        sh bench/build.sh
        python3 bench/run.py "$out/core"
        python3 bench/summarize.py "$out/core" >"$out/core.md"
        ;;
    *) echo "Unknown suite $suite" >&2; exit 2 ;;
    esac
done
