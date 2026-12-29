# PlaceOrder in the native commerce example

Run `sh examples/commerce/run.sh native verify` from the repository root.
The runner installs [the store](store.sql) and [compensation](compensate.sql)
after the payment outbox. The application and worker roles have no access to
the private `place_order` schema. There are no triggers on Medusa tables.

## Following an order

Authorization or checkout starts one version 1 execution per tenant and cart.
The cart ID becomes the order ID. Each local operation records its effect in
the transaction that writes the corresponding commerce rows. A rollback
discards both. Imported orders without an execution keep their existing lifecycle.

The application calls `shop.place_order_start(tenant, actor, cart_id)` and
`shop.place_order_record(tenant, cart_id, step, outcome, effect_id)`. The first
checks cart access. The second checks the order, payment outbox, settlement
or shipment before recording an effect. Item dispatch uses
`shop.place_order_require_dispatch(tenant, cart_id)` while holding the order lock.

An operator can inspect the timeline with these psql variables set to the
tenant and cart under investigation.

```sql
SELECT e.id, e.definition_version, e.actor, e.state, e.revision AS current_revision,
       x.revision, x.step, x.outcome, x.effect_id, x.recorded_at
FROM place_order.execution e
LEFT JOIN place_order.transition x ON x.execution_id = e.id
WHERE e.tenant = :'tenant' AND e.cart_id = :'cart_id'
ORDER BY x.revision;
```

The execution revision starts at zero. The append-only timeline uses the
cart ID for stock and order, the payment intent or local payment effect ID
for money movement, the transaction ID for settlement and the dispatch ID
for shipment and delivery. A duplicate outcome for the same step and effect
does not advance the revision. A conflicting final outcome is rejected.
The private `advance` routine checks the expected revision under a row lock.

## Recovery

An outstanding payment intent puts the execution in `waiting`. An ambiguous
result puts it in `unknown` until the same effect has a definite result.
Use the [payment reconciliation procedure](../payments/reconciliation/README.md) before
acting on ambiguous payment results. Delivery completes the execution.
A cancellation marks it compensated.

For a failed, unshipped order, build the [operator](recover_main.blood) from
the repository root. Set the output path outside the temporary workspace.

```sh
sh examples/commerce/run.sh native blood build storefront.recovery.main --release -o "$PWD/recover-order"
```

Provision a dedicated trusted cross-tenant login with schema usage and
only the three function grants shown in [the operator check](operator.sh).
Keep the login out of the API and worker. Supply its PostgreSQL URL through
`MARKET_RECOVERY_URL` for this process alone. Use the tenant, actor, cart and
current revision from the reviewed timeline.

```sh
MARKET_RECOVERY_TENANT="$tenant" MARKET_RECOVERY_ACTOR="$actor" \
MARKET_RECOVERY_CART="$cart_id" MARKET_RECOVERY_REVISION="$revision" \
MARKET_RECOVERY_URL="$operator_url" ./recover-order
```

The [Blood adapter](recover.blood) prints `reconcile-payment` for pending or
uncertain effects and `unavailable` for an ineligible or stale target. It
calls `place_order.claim` only for a failed execution. The linear claim carries
the original identity, revision and private token into `finish_recovery`, which
calls `place_order.compensate` and reports `refund-queued` or `compensated`.
After a connection failure, inspect the durable timeline before retrying.

The lease lasts 60 seconds. On a stale revision or expired lease, reread
the execution and check the domain state before reclaiming. An external
refund leaves the order and stock in place while the provider request is
pending. After confirmation the execution returns to `failed` for a fresh
claim at the new revision. Final cancellation releases stock. Dispatch is
blocked once compensation begins. A compensation claim requires an operator,
and the native payment worker handles deferred provider requests.

The recovery function requires an existing order. For abandoned carts,
follow the [payment provider procedure](../payments/README.md#cancel-an-abandoned-authorization) for authorization
voids. A local cancellation alone does not establish that a provider released
a hold.

[Store checks](checks/store.sql) cover replay, stale writers and immutable
history. [Compensation checks](checks/compensate.sql) cover offline payment,
declined capture and an uncertain external refund. The [restart check](restart.sh)
compares the [timeline](recovery.sql) before interruption and after replay.
