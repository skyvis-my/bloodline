#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
blood pkg fetch
blood build sample.fixture.main --release -o bin/bloodline
blood build plain.main --release -o bin/plain
(cd bench/elysia && bun install --frozen-lockfile)
blood build sample.scale.main --release -o bin/bloodline-scale
blood build plain.scale.main --release -o bin/plain-scale
blood build sample.payload.main --release -o bin/payload
blood build sample.allocations.main --release -o bin/allocations
