# Market and Medusa Store API

On 29 December 2026, both stores completed 33 guest orders on one Apple M4 Pro with PostgreSQL 19.0. Three orders per store warmed the servers. The next 30 pairs alternated which store went first. One Node 22.23.4 client measured wall time through HTTP response decoding and order retrieval on loopback. The [results](results.json) report nearest-rank percentiles in milliseconds.

| Operation | Market median | Market p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Browse through order retrieval | 8.355 | 10.117 | 245.660 | 277.958 |
| Completion request | 1.190 | 1.515 | 54.573 | 60.159 |
| Order retrieval | 0.412 | 0.573 | 7.022 | 8.095 |

The [earlier PostgreSQL 19 run](results-pg19-before-borm.json) recorded 38.159 ms median and 42.885 ms p95 for Market. The new run uses a shared two-connection pool, Borm query builders and a single statement for validating and claiming a new receipt.

### Connection reuse

A [second run](results-pg19-discard.json) used the same code, fixtures and PostgreSQL 19.0 binaries. The only code change in a temporary copy replaced `pool.release(move lease)` with `pool.discard(move lease)` in [dispatch](market/server.blood). The control therefore opened a fresh connection on every request. Both runs passed the same database checks.

| Market connection policy | Median | p95 |
|---|---:|---:|
| Reuse | 8.355 ms | 10.117 ms |
| Discard | 46.021 ms | 84.136 ms |

Market’s median was 81.8% lower in the pooled run. Medusa’s median also shifted from 245.660 to 307.935 ms without any Medusa code change, so timing variation contributes to the observed difference. This comparison holds the Borm version guard and Critical receipt logic constant. It does not measure their individual overhead.

### Reproduction

The [PostgreSQL 18.7 run](results-pg18.7.json) used the same workload. Market recorded 37.301 ms median and 48.263 ms p95 end to end. Medusa recorded 248.378 ms median and 308.516 ms p95. A single run per version cannot isolate the effect of the database upgrade.

Run `sh commerce/run.sh compare` from the repository root. It starts the [Market comparison app](shop/benchmark.blood) and a [Medusa 2.25.6 Store API](../high_pressure/commerce/medusa) with separate databases. The [HTTP client](../high_pressure/commerce/medusa.mjs) uses a fresh cart, one $12 tea, US guest address, free shipping and zero tax. Both application servers execute their own code and persist real orders. No actual funds move.

Both clients make ten calls per order. They browse products, create a cart, add one line, submit guest details, fetch shipping options, select delivery, create a payment collection, open a session, complete the cart and retrieve the order. Each Market POST supplies a unique idempotency key. The benchmark measures fresh submissions. Replay and conflict behavior are exercised separately by the integration client. Market uses the Alice test identity for guest details. Checkout records pending offline payment, deducts inventory and returns a receipt decision. The SQL checks verify 33 orders, 33 pending sessions, 231 Critical command receipts (including 33 checkout receipts), 231 journal entries, 33 audit entries, 33 outbox rows and 33 units sold.

Medusa uses a publishable key. The full built-in completion workflow authorizes the system payment provider, reserves inventory and returns an order. A final retrieval confirms persistence. SQL checks verify 33 orders, authorized payment sessions and reserved units. The local server has its admin UI disabled and uses in-memory locking and local events.

The difference includes the API shape, payment semantics, response sizes and amount of work. This single-client measurement cannot establish a general runtime speed ratio, throughput under contention or production latency.

The [previous native run](results-native.json) measured 35.288 ms for Market and 310.158 ms for Medusa at the median. The [first integration run](results-first.json) measured 39.834 ms and 381.024 ms. Both servers varied between runs. These historical measurements cannot isolate Critical overhead. The current run compares the [Critical core and PostgreSQL adapter](critical/) with the Medusa Store API. It excludes Critical's Borm coordinator, admission lanes, delivery worker and fleet limits. With 30 observations the p95 is the second slowest journey. See [coverage](COVERAGE.md) for gaps outside checkout.
