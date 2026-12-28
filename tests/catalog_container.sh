#!/bin/sh
# Exercise the shipped restrictions. Keep all test tools outside the worker.
set -eu
export CATALOG_IMAGE=${1:-bloodline-catalog}
compose() { docker compose -p "catalog-test-$$" -f deploy/compose.yaml "$@"; }
trap 'compose down --timeout 6' EXIT
compose up --no-build -d
cid=$(compose ps -q catalog)
test "$(docker inspect -f '{{.Config.User}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}}' "$cid")" = "65532:65532 true 33554432 16"
docker run --rm -i --network "container:$cid" --cap-drop ALL --read-only \
    --user 65532:65532 --security-opt no-new-privileges \
    python:3.13-alpine@sha256:2dafa4c95926379dcc636436837cce19e084c7c42cf65f141e011529febca06e \
    python -B - <tests/catalog_limits.py
test "$(docker inspect -f '{{.State.Running}} {{.State.OOMKilled}} {{.RestartCount}}' "$cid")" = "true false 0"
compose stop
test "$(docker inspect -f '{{.State.ExitCode}}' "$cid")" = 0
