#!/bin/sh
set -eu
cd "$(dirname "$0")"
for side in blood peer peer blood blood peer peer blood; do
    case "$side" in
        blood) url=http://127.0.0.1:18492/auth/session ;;
        peer) url=http://127.0.0.1:18491/session ;;
    esac
    printf '%s\n' "$side"
    wrk -t1 -c8 -d5s -s anonymous.lua "$url"
done
