#!/bin/sh
# Probe the worker from inside its network namespace without publishing ports.
set -eu
image=${1:-bloodline-catalog}
cid=$(docker run -d --network none "$image")
trap 'docker rm -f "$cid" >/dev/null' EXIT
docker exec -i "$cid" bash -se <<'PROBE'
test "$EUID" -eq 65532
for attempt in {1..50}; do
    if exec 3<>/dev/tcp/127.0.0.1/18670; then break; fi
    sleep 0.1
done
printf 'GET /items/42 HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' >&3
reply=$(cat <&3)
[[ "$reply" == HTTP/1.1\ 200* && "$reply" == *'{"id":42,"name":"Ada"}' ]]
exec 3>&-
exec 3<>/dev/tcp/127.0.0.1/18670
body='{"name":"Lin"}'
printf 'POST /items HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s' "${#body}" "$body" >&3
reply=$(cat <&3)
[[ "$reply" == HTTP/1.1\ 201* && "$reply" == *'{"id":42,"name":"Lin"}' ]]
echo 'Container GET and POST passed as uid 65532'
PROBE
