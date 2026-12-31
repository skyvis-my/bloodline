# Bloodline Auth

The email-code preset signs in existing accounts. It does not register users or grant application permissions. Use the [PostgreSQL HTTP example](../../tests/auth/auth_http.blood) for a complete composition with an application-owned protected route. Its mailbox is a test fixture.

## Install in a starter

From a generated API workspace, use the same Bloodline checkout that created it.

```sh
bloodline-cli extensions enable auth
bloodline-cli auth plan
bloodline-cli auth init --preset email-code --store postgres
bloodline-cli routes
bloodline-cli policy check --allowlist auth-public.txt
```

Review the two public email POSTs before accepting the generated allowlist. Init mounts the routes only when the starter entry points still match the templates. For a customized site, apply the mount below yourself and merge your existing public routes. Init keeps app edits and stops on conflicting migration files. A fresh `new DEST --with auth` already has the source and SQL, so start with the plan in that workspace.

The generated gates deny access until you supply the origin check, backend, account directory and delivery implementation. Use the [working test application](../../tests/auth/auth_http.blood) as a wiring example. Set the variables listed in `.env.auth.example` through your application's environment. The CLI does not load that file. Use `AUTH_STAGE` of development, test, staging or production and a provider sink outside local testing.

Review `sql/001.sql` through `sql/007.sql` and configure the PostgreSQL client environment, including an explicit `PGDATABASE`, for your migration role. Confirm it targets the same database as the application's `DATABASE_URL`. Run `bloodline-cli auth migrate` to apply the reviewed files under a transaction lock. The migration ledger records SHA-256 digests. Run `bloodline-cli auth doctor` for a configuration and ledger preflight. It cannot verify remote mail delivery or application authorization. Complete the [operational checks](OPERATIONS.md) before rollout.

For an existing session system, choose `auth init --preset verify-only` after enabling auth. This generates a preset declaration and environment template. It leaves route registration and persistence to your app. Enabling source alone also leaves the app unchanged.

## Reproduce the flow

Use Blood 0.0.28 and PostgreSQL with its development utilities on PATH. From the framework root run

```sh
sh tests/auth/auth_pg.sh
sh tests/auth/auth_http.sh
```

The first test checks schema constraints, concurrent migration runners, rollback, resumption and competing code consumers. The second provisions a temporary cluster, composes the actual router and store, then checks the sign-in flow. A real deployment supplies its own directory, encrypted delivery envelope and mail worker.

## Choose how much to adopt

- **Existing application with its own sessions.** Use [AuthSubject](src/identity/subject.blood) and [Identity](../../bloodline/security/identity.blood) to map verified principals into application context. Keep resource and tenant authorization in the app.
- **Stored browser sessions.** Provide the [StoredSessions](src/browser/browser.blood) operations for your own store. Use Browser.check with the request and current time. The browser adapter verifies the cookie and CSRF binding, then resolves the stored record. A session cookie by itself does not establish current access.
- **Existing directory with email codes.** Supply [LoginStore](src/identity/backend.blood) and mount [email_routes and session_routes](src/api/routes.blood). The [PostgreSQL adapter](postgres/store.blood) uses the seven migrations in [sql](sql). Stage `authpg` and the [Borm session adapter](../borm/session/driver.blood) as separate workspace members. Supply the host-owned `borm_db.Pool` to `authpg.Store`. The [integration script](../../tests/auth/auth_http.sh) shows the setup.
- **Custom endpoints.** Decode with CodeRequest or VerifyRequest. Check the origin before reading the body. Call require_login before parsing protected operations in a service backend. Use the returned subject for the application's resource check. Never use cookie presence as a final authorization decision.

For a starter using Locked, call `bloodline.locked(projects.routes(guard)).with_login("/auth", origin_gate, require_cookie)` and use `bloodline.LoginSite<projects.Member>` as the site type. This keeps the existing project guard and declares both public email endpoints. Bind LoginBackend and LoginStore before accepting traffic. The example's cookie-presence check only dispatches to the backend, which validates the session.

The [preset declarations](src/storage/presets.blood) describe the verification-only and PostgreSQL choices. Compare the plans with AuthDiff.between to inspect new public routes, settings and retained tables. Selecting a plan does not apply migrations.

## HTTP contract

| Request | Success | Requirements |
| --- | --- | --- |
| POST /auth/email/request | 202, empty body | JSON email, trusted Origin |
| POST /auth/email/verify | 200, login and Set-Cookie | JSON email and six-digit code as text, trusted Origin |
| GET /auth/session | 200, login | Signed cookie and live session |
| POST /auth/sign-out | 204, expires cookie | Live cookie, trusted Origin and X-CSRF-Token |

The login body contains id, expires_at in Unix seconds and csrf. Serve the [form](example/index.html) on the same origin. An unknown address gets the same accepted response as a known address. The store limits requests and attempts. Sign-out commits before the cookie expires. See the [operations guide](OPERATIONS.md) and [comparison notes](../../bench/auth/README.md).
