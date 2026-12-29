#!/bin/sh
# Source with work set to a private temporary directory and PostgreSQL on PATH.
# The caller stops the cluster with pg_ctl -D "$work/db".

PGHOST="${work:?set work to a private temporary directory}/sock"
PGPORT=${BANK_DB_PORT:-19632}
PGUSER=postgres
PGDATABASE=banking
case "$PGPORT" in
    *[!0-9]*) echo "BANK_DB_PORT must be numeric" >&2; return 1 ;;
esac

mkdir -m 700 "$PGHOST" || return 1
initdb -D "$work/db" -U "$PGUSER" -A reject --locale=C -E UTF8 >/dev/null || return 1
socket_dir=$(printf '%s\n' "$PGHOST" | sed "s/['\\\\]/&&/g") || return 1
cat >>"$work/db/postgresql.conf" <<CONF || return 1
listen_addresses = '127.0.0.1'
port = $PGPORT
unix_socket_directories = '$socket_dir'
password_encryption = 'scram-sha-256'
CONF
cat >"$work/db/pg_hba.conf" <<'HBA' || return 1
local all     postgres    trust
host  banking banking_app 127.0.0.1/32 scram-sha-256
HBA
pg_ctl -D "$work/db" -l "$work/postgres.log" -w start >/dev/null || return 1

BANK_PASSWORD=$(openssl rand -hex 24) || return 1
unset PGHOSTADDR
export PGHOST PGPORT PGUSER PGDATABASE BANK_PASSWORD
psql -Xq -w -v ON_ERROR_STOP=1 -d postgres <<'SQL' || return 1
\getenv app_password BANK_PASSWORD
CREATE ROLE banking_app LOGIN PASSWORD :'app_password';
ALTER ROLE banking_app SET lock_timeout = '500ms';
ALTER ROLE banking_app SET statement_timeout = '2s';
CREATE DATABASE banking;
REVOKE ALL ON DATABASE banking FROM PUBLIC;
GRANT CONNECT ON DATABASE banking TO banking_app;
SQL
psql -Xqw -v ON_ERROR_STOP=1 -c 'REVOKE CREATE ON SCHEMA public FROM PUBLIC'
