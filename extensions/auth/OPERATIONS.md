# Operating the email-code extension

This is an integration candidate. The [HTTP test](../../tests/auth/auth_http.blood) uses an in-memory mail sink. Its marker payload cannot deliver mail. A production application must provide authenticated encryption through `authpg.DeliveryEnvelope`, a compatible mail worker, its own key management and a trusted browser origin. Keep the test sink out of the application.

## Configure and qualify

1. Use separate random secrets for cookie signing, code verification and envelope encryption. Keep them outside source, generated plans and logs. Bind `LoginBackend` to the sessions whose cookie policy declares the origins, so `AUTH_TRUSTED_ORIGINS` is enforced on the email endpoints without repeating the rule. Give stored logins their own cookie name. Keep the Secure, HttpOnly and host-only defaults.
2. Review migrations 001 through 007 in [sql](sql). Apply them in order through a migration role, with a transaction, migration lock and recorded digest for each version. The schema comment identifies the base schema. It does not prove every migration ran. Grant the runtime role only the access its invoker-rights functions need. The app must never own the schema.
3. Provision existing accounts with a stable lower-hex ID. Preserve the local part of each email and lowercase the domain. Validate addresses with `canonical_email` before provisioning. Keep disabled accounts out of sign-in. Revoke their sessions when disabling them permanently.
4. Run `sh tests/auth/auth_pg.sh` and `sh tests/auth/auth_http.sh` from the repository root. Each uses disposable PostgreSQL. The HTTP test listens for database connections on loopback port 45964 by default. Set `AUTH_TEST_PORT` to change it. Confirm the routes and public allowlist in the consuming app. Only the two email POSTs should be public.
5. On a staging account, verify delivery, sign-in, a protected read, CSRF refusal, sign-out and denial with the original cookie. Confirm delivery retries do not send a superseded code. Check the logs for raw identifiers, codes, cookies and request bodies before widening exposure.

## Delivery and retention

Use the lease and generation returned by [claim_delivery](sql/006.sql) to finish or fail each job. Make downstream delivery idempotent on the event ID. Bound retries and alert on expired leases and quarantine growth. A worker must check the lease before sending. Database cancellation cannot retract a message already sent.

Call `auth.sweep_expired(now_seconds, grace_seconds, batch_size)` on a schedule. Choose the grace period from the application's retention policy and the longest active rate-limit window. Each of sessions, challenges and outbox removes at most 2,000 rows per call. Run `auth.prune_limits(now_seconds, idle_seconds, batch_size)` separately, with an idle window covering the longest throttle period. Inspect the returned counts, limit work per interval and retry skipped locks later. Review quarantined payloads separately. Never export them to ordinary logs.

## Rotation, recovery and rollback

- The login backend has a single active signing key. Replacing it invalidates existing cookies. Rotate the code key with a planned challenge reset. Retain old encryption keys only as long as needed to process queued mail or restore protected backups.
- Restore into an isolated database with delivery paused. Verify the migration ledger and account status against the current directory. Revoke restored sessions, invalidate outstanding challenges and quarantine pending mail before enabling traffic. A snapshot may predate a sign-out. Rotate signing keys and require fresh authentication.
- To roll back, disable the mount, stop the worker and expire the dedicated cookie using the same path and host policy. Keep the tables and migration ledger. Do not turn an old cookie into a trusted principal. Re-enable only after the staging flow passes again.
