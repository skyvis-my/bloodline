#!/bin/sh
# Exercise the shipped restrictions. Keep all test tools outside the worker.
set -eu
export CATALOG_IMAGE=${1:-bloodline-catalog}
mib=${CATALOG_MEMORY_MIB:-32}
limit=${CATALOG_MAX_CONNECTIONS:-auto}
if [ "$limit" = auto ]; then limit=$((mib * 16)); fi
compose() { docker compose -p "catalog-test-$$" -f deploy/compose.yaml "$@"; }
probe="bloodline-catalog-probe:$$"
trap 'compose down --timeout 6; docker image rm "$probe" >/dev/null 2>&1 || :' EXIT
docker build --target probe -f deploy/Catalog.Dockerfile -t "$probe" .
compose up --no-build -d
cid=$(compose ps -q catalog)
test "$(docker inspect -f '{{.Config.User}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}}' "$cid")" = "65532:65532 true $((mib * 1048576)) 16"
docker run --rm --ulimit nofile=8448:8448 --network "container:$cid" --cap-drop ALL --read-only \
    --user 65532:65532 --security-opt no-new-privileges \
    "$probe" 18670 "$limit"
test "$(docker inspect -f '{{.State.Running}} {{.State.OOMKilled}} {{.RestartCount}}' "$cid")" = "true false 0"
# Local cgroup v2 hosts expose the peak including socket memory. Remote
# Docker engines and Docker Desktop may not expose it to this client.
pid=$(docker inspect -f '{{.State.Pid}}' "$cid")
if [ -r "/proc/$pid/cgroup" ]; then
    group=$(sed -n 's/^0:://p' "/proc/$pid/cgroup")
    case "$group" in
        *"$cid"*)
            peak=/sys/fs/cgroup$group/memory.peak
            if [ -r "$peak" ]; then echo "Peak memory in bytes: $(cat "$peak")"; fi
            ;;
    esac
fi
compose stop
test "$(docker inspect -f '{{.State.ExitCode}}' "$cid")" = 0
