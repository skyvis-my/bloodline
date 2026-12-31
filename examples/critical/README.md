# Critical command example

Run from the Bloodline checkout with Blood 0.0.28. Choose an unused directory.

```sh
sh examples/critical/setup.sh ../commands
cd ../commands
blood pkg fetch
blood test critical
blood test hp
blood build hp.main --release -o server
```

The example installs the `critical-service` pack, adds its own HTTP application and copies its eight migrations into `sql/`. Setup does not connect to a database. The default profile is `state`. Append `archive` or `crud` to the setup command for the other profiles. Each profile needs a separate directory.

## Critical commands

The command package is separate from the HTTP application. The default installs health and the state write/status pair. Use the state write to archive or restore a project. Both operations require stored grants. The legacy bodyless archive example requires the `archive` profile, which adds two routes that require application permissions and stored grants. All presets deny commands until you implement the identity and permission hooks. Run `blood test critical` for its HTTP, admission, transaction and delivery tests. The `hp` consumer wires the server and owns two hooks in `hp/main.blood`.

1. Implement `identify` with authenticated claims. Return `.Denied` for missing or invalid credentials and `.Unavailable` for an identity provider outage. The default denies access. Never derive a tenant or principal from unverified headers. Cookie authentication is disabled.
2. Implement `permit` for the exact principal, action and project ID. Check both membership and resource access. Grant `.SetState` and `.StateStatus` independently. With the `archive` profile, also check `.Submit` and `.Status` separately. Each retry checks the current policy. The default grants no action. Keep the hooks free of network and database effects. These hooks evaluate verified claims. The coordinator owns the live grant lookup. Every operation requires a stored grant row.

A principal has a tenant of 1–96 bytes and a subject of 1–150 bytes. Use ASCII letters, digits or `.:_@~-`. The subject must be stable and unique within the tenant. For a federated tenant, return `critical.federated(tenant, issuerAlias, subject)` from `identify` for every principal. Map verified issuers to stable, distinct aliases. The encoded subject must fit 150 bytes. Never mix raw and federated subjects in one tenant. Preserve existing receipt identities or explicitly migrate them.

`critical/registry.blood` checks the complete locked mount. `critical/project.blood` implements the approved versioned change. The application receives no transaction handle. For a new operation extend the reviewed registry, scoped Borm mapping, contract and independent tests together. The generator includes only the selected command implementations and their tests. To add the archive pair or CRUD later, prepare a fresh example with the corresponding profile and review its changes before merging.

### Project lifecycle

Run `sh examples/critical/setup.sh ../commands crud`. The generated application uses `critical.projects(verify, critical.ResourcePolicy.standard())`. To expose only project reads, use `critical.ResourcePolicy.read_only()`. For state editing without create or delete, declare `critical.ResourcePolicy { readable: [.Version, .Archived], writable: [.Archived] }`. The reviewed projection is closed. Adding fields requires a new reviewed mapping.

| Request under /projects/{id} | Stored permission | Contract |
|---|---|---|
| POST /create | project.create | Empty body, initial version 1, archived false |
| GET /create/status | project.create.read | Receipt for the original creation |
| GET / | project.read | Return only version and archived, or 404 if absent or deleted |
| POST /state | project.state.write | One boolean archived, at most 256 bytes |
| GET /state/status | project.state.read | Receipt for the original state change |
| POST /delete | project.delete | Empty body, versioned logical deletion |
| GET /delete/status | project.delete.read | Receipt remains available after logical deletion |

### Bind a different CRUD resource

Choose the `crud` profile. Edit the constants in `critical/model.blood` before deploying. For example, set `MODEL_NAME` to `"devices"` and `MODEL_FLAG` to `"enabled"`. Run `bloodline-cli critical check`, `bloodline-cli routes` and `bloodline-cli openapi` from the generated app. Review the permissions and update application fixtures, including any tests pinned to the example's project names.

Each generated package serves one model. Use lowercase ASCII identifiers starting with a letter, up to 32 characters including digits and underscores. Provision `hp.devices` through an application-owned Borm migration with the same types and constraints as the projects table after migration 06, replacing archived with enabled. Keep the composite tenant and ID key. Creation starts at version 1 with both booleans false. The only accepted state document is one boolean such as `{"enabled":true}`. The lookup returns version and enabled. Treat a field rename as a contract migration and plan for outstanding receipts before changing its meaning.

Apply the generated migrations through 08 with the Borm migration owner. For parent-scoped resources set `REQUIRE_PARENT` to true. Provision a binding in `hp.resource_parents` for each tenant, model and resource before use, including creation. Give the runtime read access and only the lock-token update privilege on that table. The parent ID must be a valid key distinct from the child. A state write requires `devices.state.write` on the device and `parent.devices.state.write` on its parent for the same tenant and subject. Status uses the corresponding read permissions. A missing binding or grant denies the request.

Set `LOCK_WRITES` to true for an additional Borm update lock on existing rows. The default uses a versioned conditional mutation. Neither mode retries writes automatically. The example verifier denies requests until the application provides verified identity and authorization.

The lookup path is exactly `GET /projects/{id}` and needs no command headers. For each POST send one Idempotency-Key and one quoted If-Match version. Creation requires `If-Match: "1"` and inserts only when the ID is unused. Status requests reuse both headers. Deletion reserves the ID permanently. Provision create permission for the exact ID before creation. Apply `06_resources.sql` through Borm before rolling out any new Critical binary. Grant INSERT on hp.projects only to roles that create projects. Retire older writers before enabling delete because older builds lack the deleted filter.

Run `bloodline-cli critical check` from the generated directory. Exit 0 means the declarations and offline settings passed. Exit 1 means a rejected policy or setting. The checker does not open a database, require credentials, prove the identity hooks or test runtime grants. Startup checks the connection and probes the schema. Locked transactions use Borm grant locks and version predicates. Serializable isolation and nonzero automatic retries fail review.

### Archive example

The sample archives an existing unarchived project. With a verifier installed, send the following two requests as the same authorized caller. Both have empty bodies.

```http
POST /projects/p1/archive HTTP/1.1
Host: localhost
Idempotency-Key: example-001
If-Match: "1"

GET /projects/p1/status HTTP/1.1
Host: localhost
Idempotency-Key: example-001
If-Match: "1"
```

The key and project ID each allow 1–128 ASCII letters, digits, dots, hyphens or underscores. Supply one strong quoted decimal version from 1 through 9223372036854775806. Use opaque random keys without personal information. The receipt, audit record and outbox persist the identifiers and expected version. They omit credentials, raw headers and request bodies.

| Response | Meaning |
|---|---|
| 200 applied | The change and its evidence committed together. |
| 200 replayed | A matching receipt already exists or confirmed an ambiguous commit. |
| 200 confirmed | The status read found the matching receipt. |
| 403 | The caller lacks permission. |
| 409 | This key identifies a different resource or expected version in the same scope. |
| 412 | The project was missing, archived or at another version. The reservation rolls back. |
| 413 or 422 | Remove the body or correct the identifiers and headers. |
| 429 | The verified caller quota is exhausted. |
| 503 unavailable | The provider, capacity or execution budget prevented completion. |
| 500 | Internal failure. No driver details are returned. |
| 503 outcome_unknown | Read status with the original identity, resource, key and version. A missing receipt cannot prove rollback. |

### Project state pair

`.SetState` serves `POST /projects/{id}/state` and `.StateStatus` serves `GET /projects/{id}/state/status`. Both carry the same `Idempotency-Key` and `If-Match` headers as the archive pair, with one strong quoted version of the project. The status read uses the key, resource and version of the write it reports on.

```http
POST /projects/p1/state HTTP/1.1
Host: localhost
Idempotency-Key: example-010
If-Match: "1"
Content-Type: application/json

{"archived":true}

GET /projects/p1/state/status HTTP/1.1
Host: localhost
Idempotency-Key: example-010
If-Match: "1"
```

The write body is one strict JSON object of at most 256 bytes holding the single member `archived`, whose value must be a JSON boolean. There is no default, no coercion and no partial acceptance. A body over the limit, an extra or unknown member, a non-boolean value, trailing content or a mismatched media type fails as 413 or 422 before the transaction starts. A 412 means the project was missing, already at the requested state, or at another version, and the reservation rolls back.

A successful state reply projects its outcome as a JSON object with exactly one member, instead of the bare text label every other command outcome returns.

| Action | 200 body |
|---|---|
| `.SetState` | `{"result":"applied"}` or `{"result":"replayed"}` |
| `.StateStatus` | `{"result":"confirmed"}` |

Read `result` for these two operations only. Refusals retain the documented error bodies. Archive successes remain plain text. The 409, 429, 500 and 503 meanings and the outcome_unknown recovery rule are unchanged, and a state write reserves project versions exactly as an archive does.

`bloodline-cli openapi` reflects this shape: the `.SetState` operation documents a required request body whose schema allows only a boolean `archived`, both 200 declarations require a `result` member, and each operation carries its own `x-critical-permission` value. `bloodline-cli routes` and `bloodline-cli policy check` list the pair as guarded under the same mount, so health stays the only public route.

Access needs two independent decisions. The `identify` and `permit` hooks must accept the exact action and resource, and `hp.grants` must hold a row for that verified tenant, subject and resource with the matching permission and `enabled` true. The permission is `project.state.write` for `.SetState` and `project.state.read` for `.StateStatus`. Deny is the stored state, so a missing row and a disabled row give the same answer, and route registration never reads a grant as approval. Grant write and read separately; a caller allowed to change state does not inherit the status read.

The state command stores `v1:true` or `v1:false` with the receipt and outbox record. New audit and outbox rows store the generated event ID in the existing request_key column and omit the descriptor by default. Join new evidence to outbox by event ID. Historical audit rows use the original request key. Review any reports before switching. A reviewed StateV1 declaration can opt into the two canonical state descriptors. Equivalent JSON whitespace replays the original result. Changing the boolean, resource or expected version under the same scoped key returns 409. Status uses the original key, resource and version without a body. Bodyless archive receipts keep the empty descriptor.

The state grant is read under a shared Borm lock before reservation, including retries. A fresh recovery transaction rechecks the write grant. Status requires the separate read grant. Archive and status require separate stored grants for `project.archive` and `project.receipt.read`.

### Capacity and recovery

The smaller of HTTP workers and pool size bounds concurrent admitted requests. Critical requires at least two of each, a pool size up to 64 and a pool wait of 1–500 ms. Submissions and anonymous probes together leave one admission slot for command status. This reservation applies after HTTP dispatch. It cannot reserve a network worker. Set `HP_REQUEST_TIMEOUT_MS` above the pool wait and at most 60000 (default 2000). The server reserves a pool wait before starting new work. Use `critical.dependency_timeout(budget, ceiling_ms)` to cap downstream work. The cooperative budget cannot interrupt a blocked driver call. Configure external deadlines separately.

All workers in a process share bounded one-minute ledgers keyed by tenant and principal. Submissions cost three of 60 units and status checks cost one of 120. Each lane tracks at most 4,096 callers and 1,024 tenants per window. A tenant may spend five principal budgets per lane. Anonymous probes share a separate 600-request budget per minute. These limits are local. Set `HP_QUOTA_MODE=fleet` on every replica for shared tenant and principal limits in addition to local protection. The default is `local`. Fleet mode needs synchronized wall clocks, migration 05 and SELECT, INSERT and UPDATE rights on hp.quota. It probes the Borm locking read at startup. A shared debit commits separately before the command, so failed attempts count. An exhausted quota returns 429 and an unavailable quota store returns 503. No local fallback occurs. Monitor ledger growth and retire inactive identities under a separate maintenance role.

Write and status lanes have independent circuits. Three consecutive unavailable or internal outcomes open a lane for one second. One probe can then enter. A missing receipt remains an unknown outcome.

The default `critical.Silent` observer discards telemetry. Replace it with a `critical.Observer` to count requests by registered operation ID and response status. Use the capped elapsed_ms value for histograms. Treat the server-generated correlation_id as trace data only. It is empty if randomness fails. Never label metrics with the ID. Keep the observer nonblocking. It runs before admission permits are released.

### Optional delivery

Apply all generated migrations through Borm. Only a separate worker should provide `critical.Destination`, a Borm session and transaction services, then call `critical.deliver_one(max_attempts)` with a limit of 1–100. Supply synchronized epoch milliseconds. Implement `publish(event, timeout_ms)` with the supplied deadline and return true only on destination acknowledgement. The dispatcher reserves one second of the remaining lease for acknowledgement and declines publication on clock regression or insufficient time. For a bounded loop provide `critical.WorkerControl` and call `critical.run_worker(max_attempts, max_polls)` with 1–100000 polls. Use a dedicated Borm pool. The host implements stopping() and pause(ms). Idle and retry pauses double from 20 to 500 ms. Shutdown finishes the active delivery before exiting. Inspect the returned counts and alert on quarantine. If multiple threads poll manually, share one `critical.Publishers.new(limit)` pool (1–64), call its deliver method, back off on Busy and release each handle. The HTTP server never starts this worker.

A claim commits before publication. Generation counts attempts and fences late acknowledgements. After 30 seconds a failed or abandoned claim becomes eligible for recovery. Exhausted events are quarantined on the next eligible scan. Deduplicate by event ID even after successful publication. Keep the destination stable across retries. A worker losing a lease must not mark the event delivered. Monitor quarantine and reconcile older rows with null event IDs manually before allowing publication.

Retain receipts throughout the client retry window. Restrict access to audit and receipt identifiers. Do not log raw headers or publish the request key. A new command accepting additional inputs requires versioned comparison covering every semantic field; the state pair is the one accepted gap today, and its limit is stated above.

## Running locally

Critical startup requires two pieces of migration-owner evidence: the version 3 `critical` record from `03_capabilities.sql` and the version 4 `enforcement` marker that `04_enforcement.sql` writes to `hp.enforcement`. Missing, unreadable or incompatible evidence prevents the listener from starting. The app does not run migrations. Apply the complete sequence in order and verify grants before switching traffic. Older deployments must review compatibility before rollout.

Use a fresh development database. Review `borm migrate --directory sql --dry-run` and apply with `borm migrate --directory sql` using the migration owner's `BORM_DB_URL`. The directory holds seven Borm migrations, and `04_enforcement.sql` is the fourth reviewed step; it installs `hp.grants`, the `hp.enforcement` marker and the reserved `semantic` columns. Set `HP_DATABASE_URL` separately for a restricted application login. Grant schema usage and read access to hp.projects. Critical also needs SELECT on hp.capabilities, hp.enforcement and hp.grants, UPDATE on projects, SELECT and INSERT on receipts, and INSERT on audit and outbox. Grant the API role column-level UPDATE on `hp.grants.lock_token` only for locking reads. Only a separate provisioning role may change `enabled`. Reserve outbox delivery updates for the dispatcher. Project setup and identity provisioning belong to the application.

Run `./server` with synthetic data. Health is public on loopback. Critical probes readable project and receipt columns before serving. This does not validate write grants, the grant rows a state pair caller needs, or a running dispatcher.

## PostgreSQL state writes

The stock projects model executes the grant lock, key reservation, optional business claim, conditional update, audit and outbox in one parameterized statement inside a Borm transaction. Each step depends on the preceding result. An expired budget, failed claim, stale version or failed evidence write rolls back before commit. Replays use a fresh statement after the reservation conflict so a concurrently committed receipt is visible under READ COMMITTED. Recovery after a lost commit response still checks the live grant. Custom models, parent checks, explicit project locking and other operations keep their existing transaction paths.

### Optional single-call state writes

For the stock PostgreSQL state route with metadata-only audit, install `maintenance/state_once.sql` as the schema owner after migration 08. Grant EXECUTE on `hp.state_once_v1(text,text,text,text,bigint,boolean,text,text,bigint)` only to the application role. Set `HP_STATE_WRITE=single` and restart. Keep the existing table grants. The function runs as the caller, with a fixed search path. Startup checks function identity, volatility, caller privilege and absence of public EXECUTE or definer rights. Keep schema ownership separate from the application role.

Use this mode only when application and database clocks are synchronized. Blood passes an absolute millisecond deadline. PostgreSQL checks it on entry and after the evidence inserts, before implicit commit. Clock skew and final commit latency can affect the observed deadline. Configure server lock and statement timeouts separately. The function rolls back its changes on stale versions, duplicate business IDs, deadline expiry or SQL failure. Lost responses can require additional receipt recovery calls. Fleet quota accounting remains separate. Reads and nonstandard policies retain their existing paths. Switch back to `transaction` before retiring the function.

## Process limits

Each HTTP worker has its own Borm transaction state. All workers borrow the same PostgreSQL pool. Invalid settings fail startup.

| Variable | Default | Accepted values |
|---|---:|---|
| HP_HTTP_MODE | shared | `shared` or `dedicated` |
| HP_HTTP_WORKERS | 4 | 2–63 |
| HP_POOL_SIZE | 10 | 2–64 live PostgreSQL connections per process |
| HP_STATE_WRITE | transaction | `transaction` or `single` with the optional function installed |
| HP_STATEMENT_CACHE | 16 | 0–128 cached statements per PostgreSQL connection. Use 0 for proxies without prepared statement support. |
| HP_POOL_WAIT_MS | 250 | 1–500 milliseconds per checkout |
| HP_REQUEST_TIMEOUT_MS | 2000 | Greater than HP_POOL_WAIT_MS and at most 60000 milliseconds |
| HP_QUOTA_MODE | local | `local` or `fleet` |
| HP_PORT | 18526 | 1–65535 on loopback |

Dedicated mode is for trusted, bounded upstream connection pools. Each worker accepts one active HTTP connection, with five-second idle and read-progress limits, and owns a database pool sized to HP_POOL_SIZE divided by HP_HTTP_WORKERS, rounded down. Allow at least two database slots per worker and leave HTTP workers free for probes. Idle keep-alive connections can occupy all workers. Keep shared mode for general clients.

Size the connection budget across replicas, background workers and maintenance sessions. Leave headroom for administration. A checkout timeout bounds one pool wait. It does not limit SQL execution, row-lock waits or total request time. Configure those deadlines separately.

A Critical POST with an ambiguous database error makes one fresh receipt lookup. When the pool stays full, the two checkouts can each consume the configured wait. HTTP 503 with outcome_unknown requires a status check using the same actor, resource, If-Match and Idempotency-Key. Do not generate a new key or assume rollback.

## Prevent duplicate business actions

Apply migration 08 with the migration owner. Grant the runtime `SELECT, INSERT` on `hp.business_claims`. Supply a stable `OperationInput.business_id` or the `Business-Id` header alongside the request key, including on status requests. The tenant, operation, resource and business ID identify one action across authorized actors. A second key for that action conflicts. The claim rolls back with a failed change. Keep claims for the lifetime of the business obligation.

Omission preserves request-key-only behavior for existing callers. For operations that require this guarantee, derive or verify the identity in trusted Blood code and reject omissions. An arbitrary client identifier cannot enforce a business rule. PostgreSQL stores the unique claim in the same transaction as the receipt, change, audit and outbox.

### Outbox index maintenance

The bundled dispatcher orders eligible events by lease time and event ID using
`hp_delivery_pending`. The older `outbox_pending` index supports pending
lookups by tenant and request key. Maintaining both costs storage and an extra
index insertion per event.

If you only use the bundled dispatcher, review your query plans and custom
consumers before running [retire_legacy_pending.sql](maintenance/retire_legacy_pending.sql).
Keep the index if another consumer depends on that lookup. Run the script
as the schema owner outside a transaction. The [restore script](maintenance/restore_legacy_pending.sql)
rebuilds it concurrently. Both scripts are optional and separate from the
application migrations. Test the trade-off with the [load benchmark](../../bench/critical/README.md).
