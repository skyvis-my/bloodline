# Sourced only by the disposable prototype models runner.
# Keep the reference independent of the checked-in PostgreSQL snapshot.
ref_password=$(openssl rand -hex 24)
(
    set -eu
    trap 'if [ "$?" -ne 0 ]; then tail -25 "$work/reference.log" >&3; fi' EXIT
    export MEDUSA_DISABLE_TELEMETRY=true NODE_ENV=production
    JWT_SECRET=$(openssl rand -hex 32)
    COOKIE_SECRET=$(openssl rand -hex 32)
    export JWT_SECRET COOKIE_SECRET
    psql -Xq -v ON_ERROR_STOP=1 -c "CREATE ROLE medusa LOGIN PASSWORD '$ref_password'"
    createdb -O medusa medusa
    export DATABASE_URL="postgresql://medusa:$ref_password@127.0.0.1:$PGPORT/medusa"
    unset PGPASSWORD PGUSER PGDATABASE
    cp -R ../../extensions/borm/commerce/medusa "$work/reference"
    cd "$work/reference"
    npm ci --legacy-peer-deps --no-audit --no-fund --ignore-scripts
    node_modules/.bin/medusa db:migrate
) 3>&2 >"$work/reference.log" 2>&1
for database in medusa postgres; do
    pg_dump --schema-only --no-owner --no-privileges --schema=public "$database" > "$work/$database.dump"
    # pg_dump randomizes its guard. Medusa's workflow migration also generates
    # a fresh ULID literal per installation. Keep its type and constraint visible.
    sed -E -e '/^\\(un)?restrict /d' -e "s/^(    run_id text DEFAULT )'[0-7][0-9A-HJKMNP-TV-Z]{25}'(::text NOT NULL)$/\1'<ULID>'\2/" "$work/$database.dump" > "$work/$database.schema"
done
diff -u "$work/medusa.schema" "$work/postgres.schema"
echo "Matched Medusa public schema after db:migrate ($(grep -c '^CREATE TABLE ' "$work/medusa.schema") tables)"
