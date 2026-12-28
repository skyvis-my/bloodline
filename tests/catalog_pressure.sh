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
# The probe repeats the short bursts and only prints the summary after the last
# recovery, so a killed or stalled run cannot report a pass.
status=0
docker exec -e GOMAXPROCS=1 "$cid" /probe >"$tmp/result" 2>&1 || status=$?
cat "$tmp/result"
if [ "$status" != 0 ]; then
    echo "probe exited $status with container state $(docker inspect -f '{{.State.Running}} {{.State.OOMKilled}} {{.State.RestartCount}}' "$cid")" >&2
    exit "$status"
fi
# Keep the burst count here in step with burstCount in tests/catalog_pressure.go.
grep -q '^PASS bursts=3 refused=' "$tmp/result" || { echo "Expected the pressure summary line" >&2; exit 1; }
test "$(docker inspect -f '{{.State.Running}} {{.State.OOMKilled}} {{.RestartCount}}' "$cid")" = "true false 0"
# Local cgroup v2 hosts keep the counters a private container view may omit.
pid=$(docker inspect -f '{{.State.Pid}}' "$cid")
if [ -r "/proc/$pid/cgroup" ]; then
    group=$(sed -n 's/^0:://p' "/proc/$pid/cgroup")
    case "$group" in
        *"$cid"*)
            events=/sys/fs/cgroup$group/memory.events
            peak=/sys/fs/cgroup$group/memory.peak
            if [ -r "$events" ]; then
                grep -qx 'oom 0' "$events" || { echo "Host cgroup recorded an OOM event" >&2; exit 1; }
                grep -qx 'oom_kill 0' "$events" || { echo "Host cgroup recorded an OOM kill" >&2; exit 1; }
                echo "Host cgroup recorded no OOM"
            fi
            if [ -r "$peak" ]; then echo "Peak memory in bytes: $(cat "$peak")"; fi
            ;;
    esac
fi
