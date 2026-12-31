# Commerce provider contracts

The native worker can call three operator-configured HTTP adapters. Each is disabled until both its URL and bearer token are present. The [runner](../../run.sh) passes those settings to the worker when serving. Verification clears inherited settings and starts its own [loopback receiver](checks/mock.blood).

| Adapter | HTTPS endpoint | Bearer token |
| --- | --- | --- |
| Capture and refund | `MARKET_PAYMENT_PROVIDER_URL` | `MARKET_PAYMENT_PROVIDER_TOKEN` |
| Order email | `MARKET_EMAIL_PROVIDER_URL` | `MARKET_EMAIL_PROVIDER_TOKEN` |
| Inventory webhook | `MARKET_WEBHOOK_PROVIDER_URL` | `MARKET_WEBHOOK_PROVIDER_TOKEN` |

Use a trusted sandbox adapter and synthetic data with this disposable example. Supply the pairs through the worker environment and run `sh examples/commerce/run.sh serve`. The default mode for each channel is `generic`. Use the application-defined protocols below with your own endpoints, or choose [Stripe](../payments/README.md) for payments and Resend for email. The runner clears inherited provider settings during verification. Never connect public demo identities to real accounts.

The generic [transport](transport.blood) posts JSON to the exact endpoint with `Authorization: Bearer …` and `Idempotency-Key`. It requires HTTPS and a public address, skips redirects, applies a ten-second deadline and caps responses at 64 KiB. Do not embed credentials or query strings in URLs. Explicit `MARKET_PROVIDER_TEST=true` restricts configured URLs to HTTP on literal `127.0.0.1` with a port. All integrations in one worker must use the same mode.

The notification adapters report what the transport observed instead of one failure code: the provider's own status, an unanswered attempt, a response whose body could not be read, or a request that never left this worker. Only the provider's status is a provider decision. The payment adapter still folds everything except a status into `0`, because [its outbox](../payments/outbox.sql) has no local-fault state.

## Resend order email

For a verified sandbox sender, set `MARKET_EMAIL_PROVIDER_KIND=resend`, `MARKET_EMAIL_PROVIDER_URL=https://api.resend.com/emails`, `MARKET_EMAIL_FROM` to a single sender address, and `MARKET_EMAIL_PROVIDER_TOKEN` to a sandbox API key through the worker environment. The worker pins the endpoint, validates a single recipient and sends a plain-text order acknowledgment. An account handle without an address fails locally. Successful delivery here means that [Resend accepted the request](https://resend.com/docs/api-reference/emails/send-email) and returned a message ID. It does not track inbox delivery or bounces.

The [adapter](resend.blood) retries ambiguous responses and concurrent requests using the same dispatch key. Eight attempts of doubling backoff end a persistently failing notice in about two minutes, so the 23-hour guard is for an attempt first claimed before a long outage: the worker then refuses to send and fails the notice locally with status 410, to avoid resending beyond the [24-hour deduplication period](https://resend.com/docs/dashboard/emails/idempotency-keys). An accepted reply whose message id cannot be read is a local fault, not delivery. Inspect the provider's delivery log before manually sending again. Keep the adapter, sender and account stable while notifications are outstanding.

## Generic payments

An enabled payment adapter adds `external` to the US payment providers. Create a payment session with the existing storefront endpoint and a provider-issued reference.

```json
{"provider_id":"external","data":{"payment_reference":"sandbox_authorization_42"}}
```

The provider must supply an opaque reference from its own authorization flow. Never pass card details. It must verify that the reference belongs to the expected tenant, order and session, and that the amount and currency match. The fixture uses USD. The adapter receives `operation` (`capture` or `refund`), `tenant`, `order_id`, `session_id`, `payment_reference`, `amount_minor` and `currency`.

A fresh pending admin command returns HTTP 202. Read the payment session to observe confirmation. A replayed command can return the stored decision. The [outbox](../payments/outbox.sql) commits before the worker contacts the provider and keeps a stable operation ID across retries.

| Provider HTTP status | Local action |
| --- | --- |
| 200 or 204 | Confirm the operation and apply the ledger changes in one transaction |
| 422 | Record a definitive decline with no provider effect |
| Any other status or transport failure | Keep pending and retry with increasing delays up to 300 seconds |

Reserve 422 for a definitive no-effect decision. Treat 202 as pending. The provider must durably deduplicate the key, reject different payloads under the same key and return the original outcome on replay. Keep the same merchant account across retries. A timeout or local commit failure can occur after the remote operation succeeded. Inspect persistent pending operations before changing account configuration. This example provides no real authorization UI or bank reconciliation.

## Generic notifications

The local worker records the [handoff](../worker/provider.sql) before sending. A delivered event in the admin event feed means that local step committed. The Medusa notification status tracks external delivery separately. A disabled channel leaves its notifications pending.

The document includes `channel`, `to`, `template`, `kind`, `resource_id` and `data`. The email adapter resolves the recipient and template. The webhook adapter routes the inventory event to its configured destination. Both must deduplicate the stable `dispatch:` key. The worker fences expired leases so a late response cannot settle a newer attempt.

| What the transport observed | Local action |
| --- | --- |
| 2xx status from the provider | Confirm delivery |
| 408, 429 or 5xx status | Retry up to eight attempts with the same key |
| No answer: connect, name, deadline or mid-body failure | Retry up to eight attempts with the same key, since the provider may already have acted |
| A response body this worker could not read | Fail at once; the provider was reached but its answer is unknown |
| A request this worker refused to send | Fail at once with the local status, such as 410 or 422 |

Any other status ends in failure. The queue keeps the cause class in `last_outcome` and only a status the provider sent in `last_http_status`, which stays empty for an unanswered attempt.

## Checks

`sh examples/commerce/run.sh verify` tests opt-in, disabled providers, declines, retries and recovery against a local receiver. The [transport](transport.blood) and [Resend adapter](resend.blood) also carry `blood test` cases on a stubbed client, so request shape, the operation key and each cause class are settled without a port, process or database. The loopback receiver stays for what a stub cannot show: the reactor's HTTPS and isolated loopback policy, an effect the provider applied before it failed, and recovery across an interruption. The [wire checks](checks/run.sh) force a database error after the receiver acknowledges each payment operation. The [Stripe trial](checks/stripe.sh) verifies one authorization across two sends, then recovers the original intent after a simulated 25-hour interruption. The ledger records a single USD 25.68 capture and USD 5.68 refund. These checks do not exercise a live merchant, email or webhook service.
