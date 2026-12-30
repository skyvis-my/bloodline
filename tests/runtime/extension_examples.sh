#!/bin/sh
# Exercise the documented API commands over loopback, one isolated app at a time.
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
server=
stop() {
    if [ -n "$server" ]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
        server=
    fi
}
trap 'stop; rm -rf "$tmp"' EXIT
trap 'exit 1' INT TERM
unset EXAMPLE_DATABASE_URL EXAMPLE_REDIS_URL
BLOODLINE_EXAMPLE_TOKEN=$(openssl rand -hex 32)
BLOODLINE_WEBHOOK_SECRET=$(openssl rand -hex 32)
export BLOODLINE_EXAMPLE_TOKEN BLOODLINE_WEBHOOK_SECRET BLOODLINE_AUTH_SUBJECT=7
printf 'Authorization: Bearer %s\n' "$BLOODLINE_EXAMPLE_TOKEN" > "$tmp/member"
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP4z8DwHwAFAAH/VscvDQAAAABJRU5ErkJggg==' |
    openssl base64 -d -A > "$tmp/avatar.png"

request() {
    expected=$1
    route=$2
    shift 2
    got=$(curl -q --noproxy '*' -sS --max-time 5 -o "$tmp/body" -D "$tmp/headers" -w '%{http_code}' "$base$route" "$@")
    if [ "$got" != "$expected" ]; then
        echo "$name $route expected $expected, got $got" >&2
        cat "$tmp/body" >&2
        exit 1
    fi
}
member() { request "$@" -H "@$tmp/member"; }

if [ "$#" = 0 ]; then
    set -- core mixed
    for folder in examples/extensions/individual/* examples/extensions/packs/*; do
        [ -d "$folder" ] && set -- "$@" "${folder##*/}"
    done
fi
blood run examples/install.blood -- "$tmp/apps"
for name do
    app="$tmp/apps/$name"
    if [ "$name" = core ]; then
        mkdir "$app"
        blood build sample.minimal.main -o "$app/server"
    else
        if [ "$name" = operations ]; then (cd "$app" && blood test -k "direct booking"); fi
        (cd "$app" && blood build -o server)
    fi
    if [ "$name" = auth ]; then
        # All three fields must be checked before constructing the subject.
        if BLOODLINE_EXAMPLE_PORT=0 BLOODLINE_AUTH_SUBJECT=invalid-canary BLOODLINE_AUTH_SIGNED_AT=0 \
            "$app/server" >"$tmp/startup" 2>&1; then
            echo "Auth accepted invalid startup settings" >&2
            exit 1
        fi
        for field in BLOODLINE_EXAMPLE_PORT BLOODLINE_AUTH_SUBJECT BLOODLINE_AUTH_SIGNED_AT; do
            grep -q "^$field " "$tmp/startup"
        done
        if grep -q invalid-canary "$tmp/startup"; then exit 1; fi
    fi
    BLOODLINE_EXAMPLE_PORT=$(blood run tests/runtime/free_port.blood)
    BLOODLINE_AUTH_SIGNED_AT=$(date +%s)
    export BLOODLINE_EXAMPLE_PORT BLOODLINE_AUTH_SIGNED_AT
    base="http://127.0.0.1:$BLOODLINE_EXAMPLE_PORT"
    (cd "$app" && exec ./server) &
    server=$!
    curl -q --noproxy '*' -s --retry 4 --retry-connrefused --retry-delay 1 --max-time 3 "$base/" -o /dev/null
    kill -0 "$server"
    case "$name" in
        core)
            request 200 /books/7
            grep -q '"title":"Frankenstein"' "$tmp/body"
            request 404 /books/42
            request 422 /books/invalid ;;
        auth) request 403 /payout/verify -X POST; member 200 /payout/verify -X POST ;;
        operations)
            request 403 /books/7/reserve -X POST
            member 422 /books/7/reserve -d unexpected
            member 200 /books/7/reserve -X POST
            grep -qx reserved "$tmp/body"
            member 200 /books/7/reserve -X POST
            grep -qx unchanged "$tmp/body" ;;
        jobs)
            request 403 /digests -d abc
            member 200 /digests -d abc
            grep -q '^ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad$' "$tmp/body" ;;
        borm) request 403 /projects/7; member 503 /projects/7 ;;
        critical)
            request 403 /projects/7/state/status
            member 503 /projects/7/state/status -H 'If-Match: "1"' -H 'Idempotency-Key: archive-7' ;;
        critical-service)
            request 403 /projects/7/state -X POST
            member 503 /projects/7/state -H 'If-Match: "1"' -H 'Idempotency-Key: archive-7' -H 'Content-Type: application/json' -d '{"archived":true}' ;;
        redis-cache) request 403 /books/7/price; member 503 /books/7/price ;;
        file-storage|uploads|mixed|image-validation)
            case "$name" in
                file-storage) path=/files; field=file; mime=application/octet-stream; code=201 ;;
                image-validation) path=/images; field=image; mime=image/png; code=204 ;;
                *) path=/avatars; field=avatar; mime=image/png; code=201 ;;
            esac
            form="$field=@$tmp/avatar.png;type=$mime"
            request 403 "$path" -F "$form"
            test ! -d "$app/objects"
            member "$code" "$path" -F "$form"
            if [ "$code" = 201 ]; then cmp "$tmp/avatar.png" "$app/objects/$(cat "$tmp/body")"; fi
            if [ "$name" = mixed ]; then member 429 "$path" -F "$form"; fi ;;
        weighted-quota)
            request 403 /exports -X POST
            member 200 /exports -X POST
            member 429 /exports -X POST
            member 200 /previews -X POST ;;
        trusted-proxy)
            request 403 /proxy/trust/10.20.1.4:443
            member 200 /proxy/trust/10.21.1.4:443 -H 'X-Forwarded-For: 10.20.1.4'
            grep -q 'false' "$tmp/body" ;;
        instrumentation)
            request 200 /books
            request 403 /metrics
            member 200 /metrics
            grep -q 'route="/books"' "$tmp/body" ;;
        compression|response-cache|response-optimization)
            request 200 /books
            grep -q '"title":"Frankenstein"' "$tmp/body"
            if [ "$name" != compression ]; then
                tag=$(awk 'tolower($1)=="etag:" {print $2}' "$tmp/headers" | tr -d '\r')
                test -n "$tag"
                request 304 /books -H "If-None-Match: $tag"
            fi
            if [ "$name" != response-cache ]; then
                request 200 /books --compressed -H 'Accept-Encoding: gzip'
                grep -qi '^Content-Encoding: gzip' "$tmp/headers"
                request 200 /books -H 'Accept-Encoding: br'
                grep -qi '^Content-Encoding: br' "$tmp/headers"
            fi ;;
        receipts)
            request 403 /publish -X POST
            for version in 7 7 8; do
                code=201
                if [ "$version" = 8 ]; then code=409; fi
                member "$code" /publish -H 'Content-Type: application/json' -H 'Idempotency-Key: attempt1' -d "{\"version\":$version}"
            done
            member 200 /publish
            grep -q '"version":7' "$tmp/body" ;;
        webhooks)
            stamp=$(date +%s)
            body='{"book":7}'
            sig=$(printf '%s' "event7.$stamp.$body" | openssl dgst -sha256 -hmac "$BLOODLINE_WEBHOOK_SECRET" | awk '{print $NF}')
            request 403 /events -d "$body"
            for attempt in 1 2; do
                request 201 /events -H "X-Signed-At: $stamp" -H 'X-Event-Id: event7' -H "X-Signature: $sig" -H 'Content-Type: application/json' -d "$body"
            done
            grep -qi '^Idempotent-Replayed: true' "$tmp/headers" ;;
        *) echo "Missing wire check for $name" >&2; exit 1 ;;
    esac
    stop
    echo "Verified $name over HTTP"
done
