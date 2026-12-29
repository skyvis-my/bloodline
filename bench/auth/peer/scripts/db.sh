#!/bin/sh
set -eu

peer_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
run_dir=${PEER_RUN_DIR:-$peer_dir/.run}
pg_root=${PEER_PG_ROOT:-/tmp/bench-auth-peer}
pg_bin=${PEER_PG_BIN:-/opt/homebrew/opt/postgresql@18/bin}
cluster=$pg_root/data
log=$pg_root/postgres.log
conf=$pg_root/peer.env

pg_user=peer_test
db_name=bench_auth_peer

initdb=$pg_bin/initdb
pg_ctl=$pg_bin/pg_ctl
psql=$pg_bin/psql
createdb=$pg_bin/createdb

free_port() {
    node -e "const s=require('net').createServer();s.listen(0,'127.0.0.1',()=>{console.log(s.address().port);s.close();})"
}

status() {
    if [ -f "$conf" ]; then
        echo "config: $conf"
    else
        echo "config: absent"
    fi
    if [ -f "$cluster/postmaster.pid" ]; then
        "$pg_ctl" -D "$cluster" status | head -3
    else
        echo "cluster: stopped"
    fi
}

up() {
    command -v "$initdb" >/dev/null 2>&1 || { echo "initdb not found at $initdb; set PEER_PG_BIN" >&2; exit 1; }
    mkdir -p "$pg_root" "$run_dir"
    if [ ! -f "$conf" ]; then
        port=$(free_port)
        password=$(node -e "console.log(require('crypto').randomBytes(24).toString('hex'))")
        secret=$(node -e "console.log(require('crypto').randomBytes(32).toString('base64url'))")
        printf '%s\n' "$password" >"$pg_root/password"
        chmod 600 "$pg_root/password"
        "$initdb" -D "$cluster" -U "$pg_user" -A scram-sha-256 --pwfile="$pg_root/password" --locale=C -E UTF8 >/dev/null
        printf 'listen_addresses = %s\n' "'127.0.0.1'" >>"$cluster/postgresql.conf"
        printf 'unix_socket_directories = %s\n' "'$pg_root'" >>"$cluster/postgresql.conf"
        printf 'fsync = on\n synchronous_commit = on\n full_page_writes = on\n' >>"$cluster/postgresql.conf"
        printf 'max_connections = 100\nshared_buffers = 256MB\n' >>"$cluster/postgresql.conf"
        printf 'PEER_PG_PORT=%s\nPEER_DB_USER=%s\nPEER_DB_PASSWORD=%s\nPEER_DB_NAME=%s\nPEER_DEV_SECRET=%s\n' \
            "$port" "$pg_user" "$password" "$db_name" "$secret" >"$conf"
        chmod 600 "$conf"
    fi
    # shellcheck disable=SC1090
    . "$conf"
    if [ -z "${PEER_DEV_SECRET:-}" ]; then
        printf 'PEER_DEV_SECRET=%s\n' "$(node -e "console.log(require('crypto').randomBytes(32).toString('base64url'))")" >>"$conf"
        # shellcheck disable=SC1090
        . "$conf"
    fi
    PGPASSWORD=$PEER_DB_PASSWORD
    export PGHOST=127.0.0.1 PGPORT=$PEER_PG_PORT PGUSER=$pg_user PGPASSWORD
    if [ ! -f "$cluster/postmaster.pid" ]; then
        "$pg_ctl" -D "$cluster" -l "$log" -o "-h 127.0.0.1 -p $PEER_PG_PORT -k $pg_root" -w start >/dev/null
    fi
    if ! "$psql" -XqAt -d postgres -l >/dev/null 2>&1; then
        echo "cluster did not answer on port $PEER_PG_PORT; see $log" >&2
        exit 1
    fi
    if ! "$psql" -XqAt -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='$db_name'" | grep -q 1; then
        "$createdb" "$db_name"
    fi
    print_env
    echo "# cluster: loopback only, port $PEER_PG_PORT, data $cluster" >&2
}

print_env() {
    [ -f "$conf" ] || { echo "no cluster config at $conf; run: sh scripts/db.sh up" >&2; exit 1; }
    # shellcheck disable=SC1090
    . "$conf"
    echo "export DATABASE_URL=postgresql://$PEER_DB_USER:$PEER_DB_PASSWORD@127.0.0.1:$PEER_PG_PORT/$PEER_DB_NAME"
    echo "export BETTER_AUTH_SECRET=$PEER_DEV_SECRET"
    echo "export PEER_PG_PORT=$PEER_PG_PORT"
}

down() {
    if [ -f "$cluster/postmaster.pid" ]; then
        "$pg_ctl" -D "$cluster" -m fast -w stop >/dev/null
        echo "cluster: stopped"
    else
        echo "cluster: already stopped"
    fi
}

purge() {
    down || true
    rm -rf "$pg_root"
    echo "cluster: removed $pg_root"
}

case "${1:-status}" in
    up) up ;;
    down) down ;;
    purge) purge ;;
    env) print_env ;;
    status) status ;;
    *) echo "usage: sh scripts/db.sh up|down|purge|env|status" >&2; exit 2 ;;
esac
