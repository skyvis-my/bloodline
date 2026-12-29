# Run the PostgreSQL examples

Run these commands from the Bloodline checkout with Blood 0.0.26, PostgreSQL
server and client tools on your PATH, and OpenSSL. The examples were verified
with PostgreSQL 19. Use an unused PostgreSQL port and keep the cluster on
loopback. Each example gets a separate fixture database.

## Create a disposable cluster and install dependencies

```sh
root="$PWD"
fixture="$(mktemp -d /tmp/bloodline-postgres.XXXXXX)"
export PGHOST="$fixture" PGPORT=19590 PGUSER=fixture_owner
initdb -D "$fixture/data" -U "$PGUSER" --no-locale --encoding=UTF8 \
  --auth-local=trust --auth-host=scram-sha-256
pg_ctl -D "$fixture/data" -l "$fixture/postgres.log" \
  -o "-h 127.0.0.1 -p $PGPORT -k $fixture" -w start

export EXAMPLE_DB_PASSWORD="$(openssl rand -hex 24)"
psql -X -v ON_ERROR_STOP=1 -d postgres <<'SQL'
\getenv password EXAMPLE_DB_PASSWORD
CREATE ROLE example_api LOGIN PASSWORD :'password';
SQL

export BLOODLINE_EXAMPLE_TOKEN="$(openssl rand -hex 32)"
for example in borm critical critical-service; do
  createdb "$example"
done
blood run examples/install.blood
```

The installer pins the token's digest in each workspace. Keep using the same
token for the requests below. Every app serves `/health` publicly and denies
anonymous requests to its other routes. If `EXAMPLE_DATABASE_URL` is unset, a
valid authenticated database request returns 503.

## Borm project lookup

Seed the Borm [fixture database](individual/borm/seed.sql) and grant the
[API](individual/borm/main.blood) read access to the project table.

```sh
psql -X -v ON_ERROR_STOP=1 -d borm -f "$root/examples/extensions/individual/borm/seed.sql"
psql -X -v ON_ERROR_STOP=1 -d borm <<'SQL'
GRANT USAGE ON SCHEMA hp TO example_api;
GRANT SELECT ON hp.projects TO example_api;
SQL

export EXAMPLE_DATABASE_URL="postgresql://example_api:$EXAMPLE_DB_PASSWORD@127.0.0.1:$PGPORT/borm?sslmode=disable&connect_timeout=2"
(cd "$root/examples/extensions/individual/borm" && blood run)
```

From a second shell with the same `BLOODLINE_EXAMPLE_TOKEN`, run the requests
below. The first returns 200 and `Harbour catalog`. The second returns 404
because only another tenant owns project 8. Stop the API before starting the
next one on port 18487.

```sh
curl -i -H "Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN" http://127.0.0.1:18487/projects/7
curl -i -H "Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN" http://127.0.0.1:18487/projects/8
```

## Critical runtime reconciliation

The [fixture](individual/critical/seed.sql) records a completed bodyless
command with key `archive-7`. The [API](individual/critical/main.blood) asks
the Critical runtime to reconcile the quoted version against the receipt for
the authenticated tenant, subject, and resource.

```sh
psql -X -v ON_ERROR_STOP=1 -d critical -f "$root/examples/extensions/individual/critical/seed.sql"
psql -X -v ON_ERROR_STOP=1 -d critical <<'SQL'
GRANT USAGE ON SCHEMA critical TO example_api;
REVOKE ALL ON FUNCTION critical.fingerprint(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION critical.fingerprint(text, integer) TO example_api;
GRANT SELECT ON critical.command_history TO example_api;
SQL

export EXAMPLE_DATABASE_URL="postgresql://example_api:$EXAMPLE_DB_PASSWORD@127.0.0.1:$PGPORT/critical?sslmode=disable&connect_timeout=2"
(cd "$root/examples/extensions/individual/critical" && blood run)
```

The first request returns 200 with `confirmed`. The second quotes version 2
and returns 409 with `conflict`.

```sh
curl -i -H "Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN" \
  -H 'Idempotency-Key: archive-7' -H 'If-Match: "1"' \
  http://127.0.0.1:18487/projects/7/state/status
curl -i -H "Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN" \
  -H 'Idempotency-Key: archive-7' -H 'If-Match: "2"' \
  http://127.0.0.1:18487/projects/7/state/status
```

## Critical service command

The pack supplies no schema. For this example, apply the [sample application migrations](../critical/sql/) in filename order.
The [fixture](packs/critical-service/seed.sql) creates project 7 at version 1
and grants the example identity permission to write its state and read its
receipt. The [API](packs/critical-service/main.blood) also checks that the
authenticated caller is allowed to act on that project.

```sh
(
  set -e
  for migration in "$root/examples/critical/sql/"*.sql; do
    psql -X -v ON_ERROR_STOP=1 -d critical-service -f "$migration"
  done
  psql -X -v ON_ERROR_STOP=1 -d critical-service -f "$root/examples/extensions/packs/critical-service/seed.sql"
)
psql -X -v ON_ERROR_STOP=1 -d critical-service <<'SQL'
GRANT USAGE ON SCHEMA hp TO example_api;
GRANT SELECT ON hp.grants, hp.projects TO example_api;
GRANT UPDATE (lock_token) ON hp.grants TO example_api;
GRANT UPDATE (version, archived) ON hp.projects TO example_api;
GRANT SELECT, INSERT ON hp.receipts TO example_api;
GRANT INSERT ON hp.audit, hp.outbox TO example_api;
SQL

export EXAMPLE_DATABASE_URL="postgresql://example_api:$EXAMPLE_DB_PASSWORD@127.0.0.1:$PGPORT/critical-service?sslmode=disable&connect_timeout=2"
(cd "$root/examples/extensions/packs/critical-service" && blood run)
```

The POST returns 200 with `{"result":"applied"}`. Send the same POST with the
same key and version to get `{"result":"replayed"}`, then use the status route
to get `{"result":"confirmed"}`.

```sh
curl -i -H "Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN" \
  -H 'Idempotency-Key: archive-7' -H 'If-Match: "1"' \
  -H 'Content-Type: application/json' -d '{"archived":true}' \
  http://127.0.0.1:18487/projects/7/state
curl -i -H "Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN" \
  -H 'Idempotency-Key: archive-7' -H 'If-Match: "1"' \
  http://127.0.0.1:18487/projects/7/state/status
```

After stopping the API, stop the disposable PostgreSQL cluster with
`pg_ctl -D "$fixture/data" -w stop`.
