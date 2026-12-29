# Medusa startup can write provider records. Use a separate database containing
# only the public models so the reference cannot consult the Blood tables.
createdb -O medusa model_read
pg_dump --format=custom --no-privileges --schema=public postgres >"$work/public.dump"
cp upstream/models.cjs "$work/reference/src/scripts/models.js"
(
    set -eu
    trap 'if [ "$?" -ne 0 ]; then tail -25 "$work/read.log" >&3; fi' EXIT
    export PGUSER=medusa PGPASSWORD="$ref_password" PGDATABASE=model_read
    psql -Xq -v ON_ERROR_STOP=1 -c 'CREATE EXTENSION pg_trgm; CREATE EXTENSION unaccent'
    pg_restore --exit-on-error --no-owner --schema=public -d model_read "$work/public.dump"
    export DATABASE_URL="postgresql://medusa:$ref_password@127.0.0.1:$PGPORT/model_read"
    unset PGPASSWORD PGUSER PGDATABASE
    export MEDUSA_DISABLE_TELEMETRY=true NODE_ENV=production
    JWT_SECRET=$(openssl rand -hex 32)
    COOKIE_SECRET=$(openssl rand -hex 32)
    export JWT_SECRET COOKIE_SECRET
    cd "$work/reference"
    node_modules/.bin/medusa exec ./src/scripts/models.js
) 3>&2 >"$work/read.log" 2>&1
grep 'Verified Medusa service reads' "$work/read.log"
