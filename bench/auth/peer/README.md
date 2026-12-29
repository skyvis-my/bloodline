# Better Auth peer for `bench/auth`

Standalone TypeScript peer for the [auth comparison plan](../../../guides/project/AUTH_PLAN.md). It is a
benchmark fixture, not a shipped package: nothing here is reachable from a Blood build, and
the whole workspace runs on its own with npm and a local PostgreSQL cluster.

Sign-in is an email one-time code against a **pre-existing account directory**. There is no
password provider, no registration flow, and no mail transport — codes land in a local file
sink on loopback.

## Pins

| Component | Version |
| --- | --- |
| better-auth | 1.7.32 (npm, exact) |
| pg | 8.23.1 |
| kysely | 0.29.3 (also the bundled adapter dependency) |
| Node | 22.23.4, from `.node-version` |
| PostgreSQL | 18.7 (Homebrew), isolated cluster, never the default one |
| lockfile | `package-lock.json` committed, 35 packages, installed with `--ignore-scripts` |

`scripts/run.sh version` prints the four package versions the peer resolves at runtime.

## Run it

```sh
cd bench/auth/peer
sh scripts/run.sh install
sh scripts/run.sh setup
sh scripts/run.sh start
sh scripts/run.sh check
sh scripts/run.sh routes
sh scripts/egress.sh
sh scripts/db.sh down
```

`install` runs `npm ci --ignore-scripts`. `setup` creates the cluster and schema, seeds 10,000 accounts and checks the schema. `start` serves at `http://127.0.0.1:18491`. `check` runs 25 contract assertions and `routes` lists the mounted endpoints. The egress check asserts loopback-only TCP. The final command stops the cluster. Use `purge` to delete it.

`sh scripts/db.sh env` emits `DATABASE_URL` and a development secret; the run scripts load it
themselves. Configuration keys and defaults are in [.env.example](.env.example). The peer
refuses to start without a `postgresql://` URL, a 32-character secret, and a loopback bind
(unless `PEER_ALLOW_NON_LOOPBACK=1`, which the mail sink makes unsafe).

## The existing-account contract

`app_user` is the application's directory. Better Auth never creates or migrates it:
`user.modelName` points the user model at it, and `session`/`account` gain foreign keys to it.
[schema/app-directory.sql](schema/app-directory.sql) is applied by the peer's own setup;
[schema/auth-tables.sql](schema/auth-tables.sql) is the reviewed snapshot of what Better Auth
generated for its own tables at this pin. `scripts/schema.mjs` aborts if its migration plan
would ever touch the directory, and `scripts/schema-check.mjs` fails on drift between the live
database and `getAuthTables`.

| Planned Bloodline endpoint | Peer equivalent | Notes |
| --- | --- | --- |
| POST `/auth/email/request` | POST `/api/auth/email-otp/send-verification-otp` | `{email, type: "sign-in"}` |
| POST `/auth/email/verify` | POST `/api/auth/sign-in/email-otp` | consumes the code, creates the session, sets the cookie |
| GET `/auth/session` | GET `/api/auth/get-session`, plus the peer's own GET `/session` | the guarded route is the comparison target |
| POST `/auth/sign-out` | POST `/api/auth/sign-out` | deletes the session row |

Peer settings chosen to match the plan: 60-minute sessions, 600-second six-digit codes, three
attempts, supersede-on-resend (`resendStrategy: "rotate"`), hashed stored codes
(`storeOTP: "hashed"`), origin checks on, session cookie cache off (`cookieCache.enabled: false`)
for the primary run, `telemetry: { enabled: false }`, and `--ignore-scripts` so the install
cannot reach the network either.

## Verified locally

Against the pinned stack on Darwin arm64: 10 000 seeded accounts, `sh scripts/run.sh check`
reported **25 passed, 0 failed, 5 recorded**. It covers the bare JSON route, anonymous denial,
delivery through the sink, replay, superseded and wrong codes, guarded subject and application
reads, the 401/403 split, sign-out revocation with a stale cookie, cross-origin denial, the
sink-only delivery count, the absence of any mail transport in the lockfile, and the throttle
firing. `check.mjs` first compares `/config` against its own environment, so a peer started with
different limits fails the run instead of producing misleading assertions.

The same sequence was then repeated from a wiped workspace: `rm -rf node_modules .outbox .run`
plus a purged cluster, then `install`, `setup`, `start`, `check`. Result: 35 packages from the
lockfile in 0.6s, 10 000 accounts and both migrations in 2.9s, and the same 25 assertions.
`sh scripts/egress.sh <pid>` during a live sign-in listed only the loopback listener and one
loopback PostgreSQL connection, and `scripts/routes.mjs` counted 37 mounted endpoints under
`/api/auth` with the limiter disabled.

## Recorded differences

These are observations at 1.7.32, not defects in this fixture. They belong in the comparison
matrix and in any security-parity review.

- **Mounted surface.** 37 endpoints answer under `/api/auth` with one plugin enabled. Core
  registration and password sign-in stay mounted and answer
  `EMAIL_PASSWORD_SIGN_UP_DISABLED` / `EMAIL_PASSWORD_DISABLED` rather than disappearing.
- **Anonymous session read.** `get-session` returns `200` with body `null`, not `401`. The plan
  requires 401 for a missing or invalid session, which is why the peer also exposes its own
  guarded `/session`.
- **Session material.** The response body of `sign-in/email-otp` carries the opaque session
  handle, and the `session` table stores that handle verbatim. The plan stores only a digest of
  the handle. The cookie signature never appears in a body.
- **Session payload.** `get-session` returns the whole user record including the address. The
  planned subject type is minimal and credential-free.
- **Cookie attributes over http.** `HttpOnly`, `SameSite=Lax`, `Path=/`, `Max-Age` matching the
  configured expiry, no `Secure`. Production parity requires TLS plus explicit `Secure`.
- **Cache policy.** The peer's guarded routes send `no-store`; Better Auth's own endpoints do not
  set `cache-control` on sign-in or sign-out responses.
- **Throttle scope.** The limiter is keyed per client and path, so one address's traffic exhausts
  the budget for every other address in the same window. Load runs must size
  `PEER_RATE_MAX`/`PEER_OTP_RATE_MAX` above the offered load or record the throttles, and a
  tripped limiter answers `429` before routing, which is why `scripts/routes.mjs` retries and
  reports inconclusive paths instead of counting them.
- **Column naming.** The root `schema` option accepts per-field renames and never applies them at
  this pin (`getAuthTables` returns the logical names). An existing directory must therefore
  already use Better Auth's camelCase column names, quoted, or be exposed through a view.
- **Account status.** Better Auth does not check the directory's `status` column on resolution.
  The peer enforces it in its own guarded route, which is the plan's split between
  authentication and application policy.

## Out of scope here

Load workloads, paired repetitions, histograms, cold start, per-operation database counts, and
the Blood driver that reads this peer. The comparison harness needs a second run of this
fixture with matching limits and a freshly seeded database, per the plan's protocol.
