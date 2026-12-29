# Stripe payments

Stripe is an opt-in test-mode adapter for the commerce example's existing `external` payment provider. The application queues authorization, void, capture and refund in PostgreSQL. The worker keeps the operation pending while Stripe's result is uncertain. The default configuration serves US orders in USD.

Set `MARKET_PAYMENT_PROVIDER_KIND=stripe`, `MARKET_PAYMENT_PROVIDER_URL=https://api.stripe.com` and `MARKET_PAYMENT_PROVIDER_TOKEN` with a Stripe test-mode server key. Start the example with `sh examples/commerce/run.sh serve`. Use synthetic orders and a Stripe sandbox with the disposable example.

Quote the cart and create its payment collection. Send `POST /store/payment-collections/{collection_id}/payment-sessions` with an authorized storefront identity and a [Stripe test PaymentMethod](https://docs.stripe.com/testing):

```json
{"provider_id":"external","data":{"payment_method":"pm_card_visa"}}
```

The session opens in `pending_authorization`. Repeat the same request to read its status. Checkout can proceed when it reaches `authorized`. A confirmed decline sets `error`. The same collection and PaymentMethod return the same session, while changing the PaymentMethod returns HTTP 409. A stale quote is rejected before a Stripe authorization is dispatched, and once an authorization attempt has been claimed the cart's quote and version are frozen, including while the result is pending. Use a fresh cart and quote for a different attempt. Operators can [cancel an abandoned authorization](#cancel-an-abandoned-authorization) before checkout.

The worker creates and confirms a card [PaymentIntent](https://docs.stripe.com/api/payment_intents/create) with manual capture, using the quoted minor-unit amount and currency. It adds metadata for the tenant, order, collection and authorization ID. The storefront response contains the local session ID, amount, currency and status; amounts in storefront payment projections are minor units. Keep card data and Stripe client secrets out of the request. This sandbox flow uses methods that can authorize without customer interaction. See [Stripe's manual capture guide](https://docs.stripe.com/payments/capture-later).

An existing integration may supply an authorization from a trusted server. Create a manual-capture PaymentIntent for the quoted amount and currency with these metadata fields:

| Metadata | Value |
| --- | --- |
| `market_tenant` | The trusted commerce tenant ID |
| `market_order_id` | The cart ID, which becomes the order ID on placement |
| `market_collection_id` | The ID of the payment collection for that quote |

After authorization reaches `requires_capture`, create the storefront session with that PaymentIntent's ID:

```json
{"provider_id":"external","data":{"payment_reference":"pi_Example123"}}
```

The worker validates the PaymentIntent ID before any request. It verifies the metadata, currency, and authorized amount before capture. The local verification uses synthetic credentials on an isolated loopback server.

The adapter pins Stripe API version `2026-12-16.endive`. It posts the exact authorized amount to [Capture a PaymentIntent](https://docs.stripe.com/api/payment_intents/capture) and the exact refund amount to [Create a refund](https://docs.stripe.com/api/refunds/create). Both writes use the original outbox ID as an idempotency key and operation metadata. The worker confirms a capture only when Stripe reports the exact received amount and the expected capture marker. It confirms a refund only when Stripe reports a matching succeeded Refund object. A pending or malformed response leaves the operation pending for retry or reconciliation. A validated no-effect rejection or a matching failed or canceled refund can end the operation as failed. Native order cancellation reverses captured payments with refunds and cancels uncaptured payments; Stripe-backed orders are rejected from this native cancellation path while provider reversal is not implemented there.

A local commit can fail after Stripe succeeds. Authorization retries replay the same create request with the original outbox ID as the idempotency key. After 23 hours, authorization uses read-only [PaymentIntent search](https://docs.stripe.com/api/payment_intents/search) to locate a matching prior effect, then retrieves that object's current state. If search cannot identify a unique matching intent, the authorization remains pending for reconciliation. The next capture attempt can recover from the PaymentIntent's capture marker. Refund retries first inspect the current [refund list](https://docs.stripe.com/api/refunds/list), because Stripe may replay an older POST response. The worker checks up to 25 refunds per PaymentIntent and leaves the operation pending for reconciliation if a longer list prevents a conclusive lookup. The worker stops sending writes 23 hours after an operation's first attempt. [Stripe can expire idempotency keys after 24 hours](https://docs.stripe.com/api/idempotent_requests).

Keep the Stripe account and its mode fixed for the life of the order. The outbox remembers the adapter used for prior attempts. Reconcile pending operations before changing account settings or editing Stripe operation metadata. The example has no bank reconciliation or automatic account migration.

## Cancel an abandoned authorization

For an abandoned cart with a confirmed Stripe authorization, a trusted operator
can request cancellation before order placement. Use the tenant and original
`payauth_` effect ID from the PlaceOrder history. In psql, set `tenant` and
`authorization_id` and run the following as the database owner.

~~~sql
SELECT provider_payment.request_void(:'tenant', :'authorization_id');
~~~

Only delegate schema usage and execution of `request_void(text,text)` to
trusted cross-tenant operators. The storefront and worker cannot initiate a
void. An unknown or unconfirmed authorization returns NULL. A placed order or
ineligible hold is refused. Repeating the request returns the original
`payvoid_` intent ID. This ID acknowledges the queued request. Check the
corresponding PlaceOrder transition for its outcome.

The Stripe test worker retrieves the original PaymentIntent and checks the
authorization ID, test mode, tenant, cart, collection, currency, full amount
and zero received funds. It cancels a matching full hold with the void intent
as its idempotency key. Only a matching canceled intent with zero capturable
funds establishes release. After 23 hours it only reads provider state.
An uncertain result blocks checkout and quote edits and enters
[operator review](reconciliation/README.md). Confirmed release cancels the
session and collection and allows requoting without creating an order,
capture or refund. A verified no-effect decision leaves the original
authorization intact and ends that cancellation request. Check the provider
hold before resuming checkout.
