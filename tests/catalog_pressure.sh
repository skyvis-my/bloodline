#!/bin/sh
# Linux Docker with cgroup v2. Keep the fixture out of the shipping image.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
CGO_ENABLED=0 go build -o "$tmp/probe" tests/catalog_pressure.go
cid=$(docker run -d --read-only --network none --cap-drop ALL --security-opt no-new-privileges \
    --memory 128m --memory-swap 128m --pids-limit 32 \
    -v "$tmp/probe:/probe:ro" bloodline-catalog 18670 auto 8)
trap 'docker rm -f "$cid" >/dev/null; rm -rf "$tmp"' EXIT
docker exec -e GOMAXPROCS=1 "$cid" /probe
test "$(docker inspect -f '{{.State.Running}} {{.State.OOMKilled}} {{.RestartCount}}' "$cid")" = "true false 0"
