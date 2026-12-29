# Reviewing uncertain payments

The native example installs the queue with [the outbox](../outbox.sql).
Each attempted, pending authorization, void, capture or refund appears in
`provider_payment.reconciliation`. The age and five-minute escalation deadline
start at the first attempt and survive retries, worker crashes and handoffs.
The view computes escalation at read time. It sends no alerts. Have payment
operations poll for escalated rows and route them to the on-call reviewer.
A live delivery lease can appear here before the first response arrives.

Review is owner-only by default. For a trusted cross-tenant operations team,
grant schema usage, SELECT on the view, and EXECUTE on
`claim_review(text,text)` and `resolve_review(text,text,uuid,text,text,text)`
to dedicated database logins. Give auditors SELECT on `review_log` as needed.
Use individual authenticated logins because ownership follows `session_user`.
Keep the underlying tables and internal settlement function private.

~~~sql
SELECT * FROM provider_payment.reconciliation
ORDER BY deadline, id LIMIT 50;
~~~

Claim only when manual intervention is needed. In psql, set `tenant` and
`intent` from the queue. Use autocommit so the claim commits before provider
lookup. A null result means there is no eligible claim. Keep the token private.

~~~sql
SELECT provider_payment.claim_review(:'tenant', :'intent') AS token \gset
~~~

A claim pauses automatic delivery. After 15 minutes another reviewer can claim
the same intent with a new token. Expiry never restarts writes. If evidence
is inconclusive, leave the case pending and escalate. A timeout, missing search
result or expired lease cannot establish that money did not move.

Verify the provider account, original intent key, operation, tenant, order,
collection, amount and currency against the provider's final record. Follow
the [Stripe matching rules](../README.md) for authorization, void, capture and refund. For a void, verify that the original test PaymentIntent is canceled with zero received and capturable funds.
For a confirmed effect, set `evidence` to a durable case reference without
credentials, card data or customer details. For a confirmed authorization,
also pass the verified PaymentIntent ID as the sixth argument.

~~~sql
SELECT provider_payment.resolve_review(
    :'tenant', :'intent', :'token', 'confirmed', :'evidence');
~~~

Use `no_effect` only with definitive evidence that no effect occurred and
no in-flight request can still succeed. The database records the operator's
attestation. It cannot independently authenticate the external evidence.
A successful resolution posts through the worker's settlement checks and
records the decision atomically. False means no change. On a lost reply,
inspect `review_log` by intent ID and the queue before retrying. Inconsistent
local state aborts settlement and requires investigation. Never issue a
compensating refund just to clear the queue.

Run `sh examples/commerce/run.sh verify` for the rollback-only
[review check](check.sql) against the generic provider retry fixture.

## Monitoring

Run `psql -XqAt -v ON_ERROR_STOP=1 -f monitor.sql` as a read-only operator
every ten seconds. [The query](monitor.sql) emits an aggregate JSON heartbeat
without payment identifiers. Alert on an absent or failed poll, any expired
review or a positive escalated count. At 30 seconds inspect unresolved attempts
for a stalled worker. At five minutes escalate to the on-call reviewer.
Measure notification latency separately from database visibility.
