#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
blood pkg fetch
blood build sample.main --release -o bin/bloodline
blood build plain.main --release -o bin/plain
(cd bench/elysia && bun install --frozen-lockfile)
