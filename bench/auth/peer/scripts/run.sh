#!/bin/sh
set -eu

peer_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$peer_dir"

resolve_node() {
    want=$(tr -d ' \t\n' <.node-version)
    if [ -n "${PEER_NODE:-}" ]; then
        printf '%s' "$PEER_NODE"
        return
    fi
    if [ -x "$HOME/.nvm/versions/node/v$want/bin/node" ]; then
        printf '%s' "$HOME/.nvm/versions/node/v$want/bin/node"
        return
    fi
    found=$(command -v node)
    running=$("$found" -p 'process.versions.node')
    [ "$running" = "$want" ] || echo "note: .node-version pins $want, using $running from PATH" >&2
    printf '%s' "$found"
}

node_bin=$(resolve_node)

case "${1:-help}" in
    install)
        npm ci --ignore-scripts --no-audit --no-fund
        ;;
    db)
        shift
        exec sh scripts/db.sh "${1:-status}"
        ;;
    schema)
        shift
        eval "$(sh scripts/db.sh env)"
        exec "$node_bin" scripts/schema.mjs "$@"
        ;;
    seed)
        shift
        eval "$(sh scripts/db.sh env)"
        exec "$node_bin" scripts/seed.mjs "$@"
        ;;
    check-schema)
        eval "$(sh scripts/db.sh env)"
        exec "$node_bin" scripts/schema-check.mjs
        ;;
    start)
        shift
        eval "$(sh scripts/db.sh env)"
        exec "$node_bin" server.mjs "$@"
        ;;
    routes)
        eval "$(sh scripts/db.sh env)"
        exec "$node_bin" scripts/routes.mjs
        ;;
    check)
        shift
        eval "$(sh scripts/db.sh env)"
        exec "$node_bin" check.mjs "$@"
        ;;
    setup)
        sh scripts/db.sh up >/dev/null
        eval "$(sh scripts/db.sh env)"
        "$node_bin" scripts/schema.mjs --apply
        "$node_bin" scripts/seed.mjs
        "$node_bin" scripts/schema-check.mjs
        ;;
    version)
        "$node_bin" -p "['node ' + process.version, 'better-auth ' + require('./node_modules/better-auth/package.json').version, 'pg ' + require('./node_modules/pg/package.json').version, 'kysely ' + require('./node_modules/kysely/package.json').version].join(' | ')"
        ;;
    *)
        cat <<USAGE
usage: sh scripts/run.sh <command>

  install                 npm ci --ignore-scripts against the committed lockfile
  db up|down|status       isolated loopback PostgreSQL cluster (never the default cluster)
  setup                   schema --apply, seed, schema check
  schema [--apply]        show or run Better Auth's auth-owned migration plan
  seed [--accounts=N]     insert the existing account directory rows
  check-schema            fail if the live database drifts from the pinned schema
  start                   run the peer on the pinned Node runtime
  routes                  probe which Better Auth endpoints are actually mounted
  check [--verbose]       end-to-end contract checks against a running peer
  version                 print the pinned runtime and package versions
USAGE
        exit 2
        ;;
esac
