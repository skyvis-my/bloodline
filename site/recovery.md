# Recover a lost command response

A client sends a project change and loses the connection. Did the server commit? The Critical starter stores a receipt alongside the change, audit record and outbox event. This exercise separates a confirmed result from an unresolved attempt.

## Check the generated application

Use Blood 0.0.25 and the [pinned Borm checkout](https://skyvis-my.github.io/bloodline/profiles.html). From the framework root run the following.

```sh
cli="$PWD/bloodline-cli"
"$cli" new ../ledger --profile high-pressure --critical --db postgres
cd ../ledger
blood pkg fetch
blood test hp
blood test critical
"$cli" routes
"$cli" policy check
blood build hp.main --release -o server
```

Look for one public health route and four guarded operations. The tests cover transaction decisions with a recorder. Use a disposable PostgreSQL database for the following drill. The Enterprise lookup uses a different projects schema. Keep the databases separate.

## Prepare the state command

Apply the four migrations from this generated project in order using the [database runbook](https://skyvis-my.github.io/bloodline/starter.html). Check the version 3 capability and version 4 enforcement markers. Configure restricted runtime credentials. In `hp/main.blood` connect `identify` and `permit` to authenticated claims. Authorize the exact action and resource on each attempt.

For a synthetic principal with tenant `harbour` and subject `operator7`, have the fixture owner create the project, then have the provisioning role grant both permissions.

```sql
INSERT INTO hp.projects (tenant, id) VALUES ('harbour', 'p1');
```

```sql
INSERT INTO hp.grants (tenant, subject, resource, permission, enabled)
VALUES ('harbour', 'operator7', 'p1', 'project.state.write', true),
       ('harbour', 'operator7', 'p1', 'project.state.read', true);
```

The API role must never provision its own grants. A caller also needs the corresponding application permission. The archive pair has independent permissions. Select only `[critical.ProjectCommand.SetState]` if every mutation needs stored grants.

## Submit and reconcile

Use a fresh opaque key for each logical change. The illustrative key below belongs to one disposable fixture. Supply credentials through the configured client. The starter ships with denial enabled.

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

A confirmed command can still have an unpublished event. Run the optional dispatcher separately. Simulate a worker exit after destination acknowledgement but before recording delivery. Deduplicate by event ID when the lease expires and the event is retried. Monitor exhausted attempts in quarantine. See [delivery details](https://skyvis-my.github.io/bloodline/starter.html) and [implementation guarantees](https://skyvis-my.github.io/bloodline/implementation.html).
