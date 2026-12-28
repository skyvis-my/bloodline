#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
sh bench/dx/build.sh
blood build sample.main --release -o bin/sample
cd bench/dx
.venv/bin/python verify.py
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
.venv/bin/python run.py "$tmp/core" --check
.venv/bin/python run.py "$tmp/quick" --quick --check
.venv/bin/python run.py "$tmp/micro" --micro --check
