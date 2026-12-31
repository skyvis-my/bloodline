# Projects with Bloodline and Borm

Create a guarded PostgreSQL service with `bloodline-cli new projects --with-borm`.
Use `bloodline-cli new projects --with multi-tenant` for tenant isolation.
The older `--with-borm --tenant` flags remain supported. Both variants use the same handler in
`hp/handler.blood`. It needs only `Projects` and calls `Projects.find(id)`.
The verifier in `hp/main.blood` denies access until you implement authentication
and authorize the requested action. Resolve membership from trusted claims.
Never accept a tenant from client input alone.

From Bloodline, run `git submodule update --init borm` before
generation. An explicit `BORM_ROOT` or a checkout linked with `borm link-bloodline`
takes precedence. If the submodule is absent, the generator checks `../borm`
and then the Borm installation on PATH. Generated projects include their own
Borm and Bloodline sources and lockfile. The generator requires Python 3 with
the standard library.

## Verify the project

From the generated directory with Blood 0.0.28 installed, run

```sh
blood pkg fetch --frozen
bloodline-cli doctor
bloodline-cli policy check
bloodline-cli explain Projects.find
blood test hp
```

The policy check compares the model and policy with generated bindings and
initial SQL. It does not inspect live grants or authorize requests. For tenant
projects, `blood test hp` alone skips live isolation. Run
`bloodline-cli test isolation` with `HP_TEST_DATABASE_URL` set to
a disposable TCP PostgreSQL admin URI. The runner creates and removes its own
database and role. Keep that credential separate from the application.

## Connect the application

The generated server uses `tls.Disabled` and `crypto.Unaudited` for local
development. Before production use, supply vetted providers and require
verified TLS for PostgreSQL.

Apply `sql/01_projects.sql` as a migration role in a fresh database. Give the
runtime role only schema usage and SELECT on `public.projects` for this lookup.
Use a non-owner without superuser or BYPASSRLS privileges. Set `HP_DATABASE_URL`
to its PostgreSQL URL with a host and run `blood run hp.main`.
Startup settings in `hp/settings.blood` validate the URL, workers, pool limits
and `HP_PORT` (default 18526) before opening the pool. GET /projects/1 stays
forbidden until the verifier authorizes access. Do not give handlers a pool
or unrestricted SQL.

## Change the model

Edit `hp/model.blood` and `hp/model.borm.json`. In a tenant application
classify every model as tenant-owned or explicitly global. The default request
provider allows only projects. Review provider permissions before adding tables.
Run `tools/repository generate` to generate the initial schema and bindings.
It refuses to overwrite differing SQL. Preserve applied migrations and use
reviewed follow-up migrations for existing databases. The initial schema check
compares against the original starter migration and requires adapting when
adopting a migration history.

## Request boundaries

The tenant starter checks the restricted role and the generated RLS boundary
before serving. It sets a five-second monotonic request budget. Both profiles
pin the connection through commit or rollback. To isolate a recoverable
operation, add `Savepoints` to your handler's needs and use
`nested(|| { Projects.find(id)? })?`. Keep nested operations sequential.
Failed cleanup prevents a commit. The tenant worker entry point accepts a
captured job scope and requires fresh authorization and a new deadline.
