# Commerce provider contracts

The native worker can call three operator-configured HTTP adapters. Each is disabled until both its URL and bearer token are present. The [runner](../../run.sh) passes those settings to the worker when serving. Verification clears inherited settings and starts its own [loopback receiver](checks/mock.blood).

| Adapter | HTTPS endpoint | Bearer token |
| --- | --- | --- |
| Capture and refund | `MARKET_PAYMENT_PROVIDER_URL` | `MARKET_PAYMENT_PROVIDER_TOKEN` |
| Order email | `MARKET_EMAIL_PROVIDER_URL` | `MARKET_EMAIL_PROVIDER_TOKEN` |
| Inventory webhook | `MARKET_WEBHOOK_PROVIDER_URL` | `MARKET_WEBHOOK_PROVIDER_TOKEN` |

Use a trusted sandbox adapter and synthetic data with this disposable example. Supply the pairs through the worker environment and run `sh examples/commerce/run.sh serve`. There is no vendor-specific SDK or credential in the example. These are application-defined protocols. A provider that uses its own wire format needs an adapter.

The [transport](transport.blood) posts JSON to the exact endpoint with `Authorization: Bearer …` and `Idempotency-Key`. It requires HTTPS and a public address, skips redirects, applies a ten-second deadline and caps responses at 64 KiB. Do not embed credentials or query strings in URLs. Explicit `MARKET_PROVIDER_TEST=true` restricts configured URLs to HTTP on literal `127.0.0.1` with a port and path. All integrations in one worker must use the same mode.

## Payments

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

## Notifications

The local worker records the [handoff](../worker/provider.sql) before sending. A delivered event in the admin event feed means that local step committed. The Medusa notification status tracks external delivery separately. A disabled channel leaves its notifications pending.

The document includes `channel`, `to`, `template`, `kind`, `resource_id` and `data`. The email adapter resolves the recipient and template. The webhook adapter routes the inventory event to its configured destination. Both must deduplicate the stable `dispatch:` key. A 2xx response confirms delivery. Transport failures, 408, 429 and 5xx responses retry up to eight attempts. Other responses end in failure. The worker fences expired leases so a late response cannot settle a newer attempt.

## Checks

`sh examples/commerce/run.sh verify` tests opt-in, disabled providers, declines, retries and recovery against a local receiver. The [wire checks](checks/run.sh) force a database error after the receiver acknowledges each payment operation. They verify repeated request keys at the receiver and a single USD 25.68 capture and USD 5.68 refund in the ledger. These checks do not exercise a live merchant, email or webhook service.
