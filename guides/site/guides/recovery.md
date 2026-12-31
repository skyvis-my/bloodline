# Recover a lost command response

A client sends a project change and loses the connection. Did the server commit? The Critical example stores a receipt alongside the change, audit record and outbox event. This exercise separates a confirmed result from an unresolved attempt.

## Check the generated application

Use Blood 0.0.28 and follow the [database starter guide](../../../extensions/borm/README.md) to install the matching Borm migration CLI. From the framework root run the following.

```sh
cli="$PWD/bloodline-cli"
sh examples/critical/setup.sh ../ledger
cd ../ledger
blood pkg fetch
blood test hp
blood test critical
"$cli" routes
"$cli" policy check
blood build hp.main --release -o server
```

Look for one public health route and two guarded operations, the state write and its status lookup. The tests cover transaction decisions with a recorder. Use a disposable PostgreSQL database for the following drill. The Borm lookup uses a different projects schema. Keep the databases separate.

## Prepare the state command

Apply the seven migrations from the example in order using the [database runbook](../../../examples/critical/README.md). Check the version 3 capability and version 4 enforcement markers. Configure restricted runtime credentials. In `hp/main.blood` connect `identify` and `permit` to authenticated claims. Authorize the exact action and resource on each attempt.

For a synthetic principal with tenant `harbour` and subject `operator7`, have the fixture owner create the project, then have the provisioning role grant both permissions.

```sql
INSERT INTO hp.projects (tenant, id) VALUES ('harbour', 'p1');
```

```sql
INSERT INTO hp.grants (tenant, subject, resource, permission, enabled)
VALUES ('harbour', 'operator7', 'p1', 'project.state.write', true),
       ('harbour', 'operator7', 'p1', 'project.state.read', true);
```

The API role must never provision its own grants. A caller also needs the corresponding application permission. The default profile requires stored grants for both state operations. The optional `archive` routes require both application permissions and stored grants. Provision `project.archive` for writes and `project.receipt.read` for status reads.

## Submit and reconcile

Use a fresh opaque key for each logical change. The illustrative key below belongs to one disposable fixture. Supply credentials through the configured client. The example denies access by default.

```http
POST /projects/p1/state HTTP/1.1
Host: localhost:18526
Content-Type: application/json
Idempotency-Key: exercise-010
If-Match: "1"
Content-Length: 17

{"archived":true}
```

A first success returns `{"result":"applied"}`. Simulate losing that response by ignoring it. Ask for status as the same principal, keeping the original expected version even after the project advances.

```http
GET /projects/p1/state/status HTTP/1.1
Host: localhost:18526
Idempotency-Key: exercise-010
If-Match: "1"
```

A matching receipt returns `{"result":"confirmed"}`. If the connection drops or the write returns `503 outcome_unknown`, preserve the same identity, operation, resource, key, version and semantic input. A missing receipt alone cannot establish rollback. Reconcile unresolved attempts before creating another logical command.

## Change one variable at a time

| After the first success | Expected observation |
|---|---|
| Repeat the write with equivalent JSON whitespace | 200 replayed |
| Reuse the key with `false` | 409 conflict |
| Use a new key with stale version 1 | 412 precondition failed |
| Disable the stored read grant and request status | 403 even though the receipt exists |
| Submit a string instead of a boolean with valid permissions | 422 before mutation |

Check that p1 is archived at version 2. Verify exactly one matching receipt, audit record and outbox event for the committed transition. The semantic descriptor for this write is `v1:true`. A rollback must leave no partial evidence.

## Distinguish delivery from commit

A confirmed command can still have an unpublished event. Run the optional dispatcher separately. Simulate a worker exit after destination acknowledgement but before recording delivery. Deduplicate by event ID when the lease expires and the event is retried. Monitor exhausted attempts in quarantine. See [delivery details](../../../examples/critical/README.md) and [implementation guarantees](https://skyvis-my.github.io/bloodline/implementation.html).

## Verified results

On 29 December 2026 (Malaysia time), a generated Critical application ran against disposable PostgreSQL with synthetic claims and separate stored read and write grants. The client submitted the change, then used the original key and version to recover its result. This simulated a lost response by ignoring the first reply. The test did not interrupt a database commit.

| Request in execution order | Observed HTTP response |
|---|---|
| Set archived to true at version 1 | 200 · `{"result":"applied"}` |
| Read status with the original key and version | 200 · `{"result":"confirmed"}` |
| Repeat with different JSON whitespace | 200 · `{"result":"replayed"}` |
| Change the boolean under the same key | 409 · `conflict` |
| Submit a new key at stale version 1 | 412 · `stale` |
| Read status after revoking the stored read grant | 403 · `{"error":"denied"}` |
| Submit a string with the write grant still enabled | 422 · `{"error":"invalid"}` |

### Check the committed evidence

Run these read-only queries as a fixture owner in the fresh exercise database. The application role does not need general audit access.

```sql
SELECT version, archived FROM hp.projects
WHERE tenant = 'harbour' AND id = 'p1';

SELECT 'receipts' AS source, count(*) AS rows_seen, min(semantic) AS descriptor
FROM hp.receipts WHERE tenant = 'harbour' AND resource = 'p1'
UNION ALL
SELECT 'audit', count(*), min(semantic) FROM hp.audit
WHERE tenant = 'harbour' AND resource = 'p1'
UNION ALL
SELECT 'outbox', count(*), min(semantic) FROM hp.outbox
WHERE tenant = 'harbour' AND resource = 'p1';
```

The project finished at version **2** with `archived = true`. Each evidence table contained **one row** with descriptor `v1:true`. Counting across all keys for p1 also catches an unexpected reservation left by the stale request.

### Recover a failed delivery acknowledgement

A separate PostgreSQL fixture used a test destination and an injected clock. The destination accepted an event, but the dispatcher lacked permission to update the delivered flag. PostgreSQL rejected the acknowledgement. The row remained undelivered at generation 1.

After restoring that permission, the test started a fresh worker 1 ms into the lease. It returned `Delivery.Idle`. At 30,001 ms the next worker published the **same event ID**, returned `Delivery.Sent` and left the row delivered at generation 2. The destination can receive a duplicate even when the command commits only once. Deduplicate by event ID. This drill used a local sink and did not test an external broker.
